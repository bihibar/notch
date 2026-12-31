import AppKit
import CoreLocation
import MapKit
import NotchCore
import SwiftUI

/// Where the user is, what's around, and the way somewhere. It only looks when a question needs it, roughly, and never in the background.
/// The assistant gets names and distances. Coordinates stay in here, for the maps.
@MainActor
enum Whereabouts {
    /// Places that came up, by name.
    private static var spots: [String: CLLocationCoordinate2D] = [:]
    private static var routes: [String: MapSketch] = [:]
    private static var last: CLLocation?
    private static let finder = Finder()

    // MARK: Here

    /// A few minutes old is good enough.
    static func here() async throws -> CLLocation {
        if let last, last.timestamp.timeIntervalSinceNow > -300 { return last }
        let found = try await SystemPrompt.allowing { try await finder.find() }
        last = found
        return found
    }

    /// A part of town and its city, as a finished line.
    static func describe() async throws -> String {
        let spot = try await here(), place = try? await CLGeocoder().reverseGeocodeLocation(spot).first
        let names = [place?.subLocality, place?.locality ?? place?.administrativeArea, place?.country].compactMap { $0 }
        guard let name = names.first else { throw ToolError("The place has no name on the map.") }
        remember(name, spot.coordinate)
        return "place: \(name) | \(names.dropFirst().joined(separator: ", "))"
    }

    /// For the weather: a city, and a spot that's no more exact than a forecast is.
    static func forecastSpot() async throws -> Forecast.Spot {
        let spot = try await here(), place = try? await CLGeocoder().reverseGeocodeLocation(spot).first
        func rough(_ degrees: Double) -> Double { (degrees * 50).rounded() / 50 }
        let name: String = place?.locality ?? place?.administrativeArea ?? "Here"
        return Forecast.Spot(name: name, latitude: rough(spot.coordinate.latitude), longitude: rough(spot.coordinate.longitude))
    }

    // MARK: Around

    static func nearby(_ words: String, near place: String?) async throws -> String {
        let center = if let place { try await find(place).location } else { try await here() }
        let found = try await search(words, around: center, meters: 2500).compactMap { item in item.placemark.location.map { (item, $0.distance(from: center)) } }.filter { $0.1 < 25_000 }.sorted { $0.1 < $1.1 }
        var seen: Set<String> = []
        let lines = found.compactMap { item, away -> String? in
            guard let name = item.name.map(clean), seen.insert(name.lowercased()).inserted, seen.count <= 5 else { return nil }
            remember(name, item.placemark.coordinate)
            let what: String = kind(item) ?? words.prefix(1).uppercased() + words.dropFirst(), street: String = item.placemark.thoroughfare.map(clean) ?? ""
            return ["place: \(name)", what, distance(away), street].filter { !$0.isEmpty }.joined(separator: " | ")
        }
        guard !lines.isEmpty else { throw ToolError("Apple Maps knows none nearby. Search the web, naming the area.") }
        return lines.joined(separator: "\n") + "\n(Nearest first. Apple Maps doesn't say how good they are or when they're open: search the web for that.)"
    }

    private static func kind(_ item: MKMapItem) -> String? {
        guard let name = item.pointOfInterestCategory?.rawValue.replacingOccurrences(of: "MKPOICategory", with: "") else { return nil }
        let words = name.reduce(into: "") { $0 += $1.isUppercase && !$0.isEmpty ? " " + $1.lowercased() : String($1) }
        return words.isEmpty ? nil : words
    }

    private static func search(_ words: String, around center: CLLocation, meters: Double, onlyPlaces: Bool = false) async throws -> [MKMapItem] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = words
        if onlyPlaces { request.resultTypes = .pointOfInterest }
        request.region = MKCoordinateRegion(center: center.coordinate, latitudinalMeters: meters * 2, longitudinalMeters: meters * 2)
        do { return try await MKLocalSearch(request: request).start().mapItems } catch {
            if (error as? MKError)?.code == .placemarkNotFound { return [] }
            throw ToolError("Apple Maps couldn't be reached. Search the web instead.")
        }
    }

    /// A place by its name: one that came up, or the best match on the map, near the user if it's known where that is.
    private static func find(_ name: String, around place: CLLocation? = nil) async throws -> (name: String, location: CLLocation) {
        let own = name.lowercased().split { !$0.isLetter }.filter { !["my", "the", "our"].contains($0) }
        if own.count == 1, ["home", "house", "work", "office", "flat", "apartment"].contains(own[0]) { throw ToolError("The map doesn't know the user's own places. Use the address you remember, or ask for it once and remember it.") }
        if let known = spots[key(name)] { return (name, CLLocation(latitude: known.latitude, longitude: known.longitude)) }
        let around = place ?? last
        let center = around ?? CLLocation(latitude: 0, longitude: 0), meters: Double = around == nil ? 5_000_000 : 20_000
        async let places = search(name, around: center, meters: meters, onlyPlaces: true)
        let all = try await search(name, around: center, meters: meters) + ((try? await places) ?? [])
        // "Lisbon Airport" isn't Lisbon: the one with the most of its words, and one that is an airport before a street named after it.
        func plain(_ text: String) -> String { text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
        let words = plain(name).split { !$0.isLetter && !$0.isNumber }
        func fit(_ item: MKMapItem) -> Int {
            let kind = plain(kind(item) ?? ""), text = plain((item.name ?? "") + " " + (item.placemark.title ?? "")) + " " + kind
            return words.count { text.contains($0) } * 2 + (words.contains { kind.contains($0) } ? 1 : 0)
        }
        let best = all.map(fit).max(), fitting = all.filter { fit($0) == best && $0.placemark.location != nil }
        func away(_ item: MKMapItem) -> Double { around.flatMap { item.placemark.location?.distance(from: $0) } ?? 0 }
        // Apple's order, unless another is much nearer: "the castle" is the one in town.
        let nearest = fitting.min { away($0) < away($1) }
        guard let item = nearest.flatMap({ near in fitting.first.map { away($0) > away(near) * 4 ? near : $0 } }), let location = item.placemark.location else { throw ToolError("Apple Maps knows no \(name).") }
        let found = clean(item.name ?? name)
        remember(found, location.coordinate)
        return (found, location)
    }

    // MARK: The way

    static func route(to: String, from: String?, by way: String) async throws -> String {
        let start: (name: String, location: CLLocation) = if let from { try await find(from) } else { ("Here", try await here()) }
        let end = try await find(to, around: start.location), request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: start.location.coordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: end.location.coordinate))
        request.transportType = way == "walk" ? .walking : way == "transit" ? .transit : .automobile
        let symbol = way == "walk" ? "walk" : way == "transit" ? "train" : "car"
        var sketch = MapSketch(id: "\(start.name)>\(end.name)>\(way)", pins: [end.location.coordinate], here: start.location.coordinate)
        let time: TimeInterval, meters: Double
        do {
            // For buses and trains Apple says how long it takes, but not the way.
            if way == "transit" {
                let answer = try await MKDirections(request: request).calculateETA()
                (time, meters) = (answer.expectedTravelTime, answer.distance)
            } else {
                guard let route = try await MKDirections(request: request).calculate().routes.first else { throw MKError(.directionsNotFound) }
                (time, meters) = (route.expectedTravelTime, route.distance)
                sketch.line = route.polyline.thinned(to: 160)
            }
        } catch {
            throw ToolError("Apple Maps has no way there by \(symbol). In a straight line it's \(distance(end.location.distance(from: start.location))). Try another way of getting there, or search the web.")
        }
        remember(end.name, end.location.coordinate)
        routes[key(end.name)] = sketch
        let minutes = max(1, Int((time / 60).rounded())), arrives = Date().addingTimeInterval(time).formatted(date: .omitted, time: .shortened)
        let long = minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
        return "trip: \(start.name) | \(end.name) | \(long) | \(distance(meters)) | there at \(arrives) | \(symbol)"
    }

    /// For a reminder that comes up at a place.
    static func reminderSpot(_ name: String) async throws -> (name: String, location: CLLocation) {
        if ["here", "this place"].contains(name.lowercased()) { return ("Here", try await here()) }
        _ = try? await here()
        return try await find(name)
    }

    // MARK: Showing it

    static func map(to name: String) -> MapSketch? { routes[key(name)] }

    static func map(of names: [String]) -> MapSketch? {
        let pins = names.map { spots[key($0)] }
        guard !pins.isEmpty, pins.allSatisfy({ $0 != nil }) else { return nil }
        // Unless they're somewhere else altogether, it shows how they lie from here.
        let here = last.flatMap { here in pins.contains { CLLocation(latitude: $0!.latitude, longitude: $0!.longitude).distance(from: here) < 20_000 } ? here.coordinate : nil }
        return MapSketch(id: names.joined(separator: ">"), pins: pins.compactMap { $0 }, here: here)
    }

    static func open(_ name: String) {
        show([URLQueryItem(name: "q", value: name)] + (spots[key(name)].map { [URLQueryItem(name: "ll", value: "\($0.latitude),\($0.longitude)")] } ?? []))
    }

    static func openDirections(to name: String, by symbol: String) {
        show([URLQueryItem(name: "daddr", value: spots[key(name)].map { "\($0.latitude),\($0.longitude)" } ?? name), URLQueryItem(name: "dirflg", value: symbol.contains("walk") ? "w" : symbol.contains("tram") || symbol.contains("bus") ? "r" : "d")])
    }

    private static func show(_ items: [URLQueryItem]) {
        var place = URLComponents()
        (place.scheme, place.host, place.queryItems) = ("maps", "", items)
        if let url = place.url { NSWorkspace.shared.open(url) }
    }

    /// Only so many, so it doesn't grow over days.
    static func remember(_ name: String, _ spot: CLLocationCoordinate2D) {
        if spots.count > 60 { spots = [:]; routes = [:] }
        spots[key(name)] = spot
    }

    private static func key(_ name: String) -> String { name.lowercased().filter { $0.isLetter || $0.isNumber } }
    private static func clean(_ name: String) -> String { name.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ") }
    private static func distance(_ meters: Double) -> String {
        let formatter = MKDistanceFormatter()
        formatter.unitStyle = .abbreviated
        return formatter.string(fromDistance: meters)
    }

    /// Asks once, waits for the answer, and stops.
    private final class Finder: NSObject, CLLocationManagerDelegate {
        private lazy var manager: CLLocationManager = {
            let manager = CLLocationManager()
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            manager.delegate = self
            return manager
        }()
        private var waiting: [CheckedContinuation<CLLocation, Error>] = []

        func find() async throws -> CLLocation {
            let isAsking = manager.authorizationStatus == .notDetermined
            guard isAsking || Permission.location.isGranted else { throw MissingPermission(permission: .location) }
            return try await withCheckedThrowingContinuation { answer in
                waiting.append(answer)
                if isAsking { manager.requestWhenInUseAuthorization() } else { manager.requestLocation() }
                Task {
                    try? await Task.sleep(for: .seconds(isAsking ? 45 : 12))
                    finish(.failure(ToolError("The Mac couldn't tell where it is. Ask the user for the place.")))
                }
            }
        }

        private func finish(_ result: Result<CLLocation, Error>) {
            let all = waiting
            waiting = []
            all.forEach { $0.resume(with: result) }
        }

        nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            MainActor.assumeIsolated {
                guard !waiting.isEmpty, manager.authorizationStatus != .notDetermined else { return }
                if Permission.location.isGranted { self.manager.requestLocation() } else { finish(.failure(MissingPermission(permission: .location))) }
            }
        }

        nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
            guard let found = locations.last else { return }
            MainActor.assumeIsolated { finish(.success(found)) }
        }

        nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
            MainActor.assumeIsolated {
                if (error as? CLError)?.code == .denied { finish(.failure(MissingPermission(permission: .location))) } else { finish(.failure(ToolError("The Mac couldn't tell where it is. Ask the user for the place."))) }
            }
        }
    }
}

private extension MKPolyline {
    /// A picture this small doesn't need every bend.
    func thinned(to count: Int) -> [CLLocationCoordinate2D] {
        let all = UnsafeBufferPointer(start: points(), count: pointCount), step = max(1, all.count / count)
        return all.indices.filter { $0 % step == 0 || $0 == all.count - 1 }.map { all[$0].coordinate }
    }
}

/// What to draw on a map.
struct MapSketch: Equatable {
    let id: String
    var pins: [CLLocationCoordinate2D]
    var here: CLLocationCoordinate2D?
    var line: [CLLocationCoordinate2D] = []

    static func == (one: Self, other: Self) -> Bool { one.id == other.id }

    /// Everything on it, with room around it for the pins.
    var area: MKCoordinateRegion {
        let all = pins + line + (here.map { [$0] } ?? [])
        let box = all.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize(width: 1, height: 1))) }
        var region = MKCoordinateRegion(box)
        region.span = MKCoordinateSpan(latitudeDelta: max(0.003, region.span.latitudeDelta * 1.7), longitudeDelta: max(0.004, region.span.longitudeDelta * 1.3))
        return region
    }
}

/// Apple's map as a still picture, along the top of a card. Its room is there from the start, so nothing moves when it arrives.
struct MapPicture: View {
    static let height: CGFloat = 146, margin: CGFloat = 6
    let map: MapSketch
    @State private var picture: Picture?

    fileprivate struct Picture { var image: NSImage, pins: [CGPoint], here: CGPoint?, line: [CGPoint] }
    @MainActor private static var drawn: [(id: String, picture: Picture)] = []

    var body: some View {
        GeometryReader { place in
            let size = CGSize(width: max(1, place.size.width - Self.margin * 2), height: Self.height), shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            ZStack(alignment: .topLeading) {
                shape.fill(.white.opacity(0.05))
                if let picture {
                    ZStack(alignment: .topLeading) {
                        Image(nsImage: picture.image).resizable()
                        if picture.line.count > 1 {
                            let line = Path { $0.addLines(picture.line) }
                            line.stroke(.black.opacity(0.35), style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                            line.stroke(LinearGradient(colors: [Color(hue: 0.57, saturation: 0.75, brightness: 1), Color(hue: 0.52, saturation: 0.6, brightness: 1)], startPoint: .leading, endPoint: .trailing), style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
                        }
                        if let here = picture.here { Circle().fill(.blue).stroke(.white, lineWidth: 3).frame(width: 14, height: 14).shadow(color: .black.opacity(0.4), radius: 3).position(here) }
                        ForEach(Array(picture.pins.enumerated().reversed()), id: \.offset) { index, spot in Pin(number: picture.pins.count > 1 ? index + 1 : nil).position(spot) }
                    }
                    .clipShape(shape).transition(.opacity)
                }
                shape.strokeBorder(.white.opacity(0.1), lineWidth: 1)
            }
            .frame(width: size.width, height: size.height).padding(Self.margin)
            .task(id: map.id) {
                if picture == nil, let ready = Self.drawn.first(where: { $0.id == map.id }) { picture = ready.picture; return }
                guard let made = await Self.draw(map, size) else { return }
                Self.drawn = Self.drawn.suffix(3) + [(map.id, made)]
                withAnimation(.easeOut(duration: 0.25)) { picture = made }
            }
        }
    }

    private static func draw(_ map: MapSketch, _ size: CGSize) async -> Picture? {
        let area = map.area, spots = map.pins + (map.here.map { [$0] } ?? []) + map.line
        let order = MapOrder(area: [area.center.latitude, area.center.longitude, area.span.latitudeDelta, area.span.longitudeDelta], width: size.width, height: size.height, spots: spots.map { [$0.latitude, $0.longitude] })
        guard let made = await order.send(), made.points.count == spots.count, let image = NSImage(data: made.image) else { return nil }
        image.size = size
        let points = made.points.map { CGPoint(x: $0[0], y: $0[1]) }, first = map.pins.count
        return Picture(image: image, pins: Array(points[..<first]), here: map.here == nil ? nil : points[first], line: Array(points[(first + (map.here == nil ? 0 : 1))...]))
    }
}

/// A map to draw, by a second Notch that ends once it's drawn: MapKit keeps about 80 MB for as long as the process that used it runs.
struct MapOrder: Codable, Sendable {
    struct Made: Codable { var image: Data, points: [[Double]] }
    static let argument = "map"

    var area: [Double], width: Double, height: Double, spots: [[Double]]

    func send() async -> Made? {
        guard let program = Bundle.main.executableURL, let order = try? JSONEncoder().encode(self) else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> Made? in
            let process = Process(), into = Pipe(), out = Pipe()
            (process.executableURL, process.arguments) = (program, [Self.argument])
            (process.standardInput, process.standardOutput, process.standardError) = (into, out, FileHandle.nullDevice)
            guard (try? process.run()) != nil else { return nil }
            try? into.fileHandleForWriting.write(contentsOf: order)
            try? into.fileHandleForWriting.close()
            let answer = out.fileHandleForReading.readDataToEndOfFile()
            return try? JSONDecoder().decode(Made.self, from: answer)
        }.value
    }

    /// The second Notch: reads the order, writes the picture, and ends.
    @MainActor static func serve() -> Never {
        guard let order = try? JSONDecoder().decode(MapOrder.self, from: FileHandle.standardInput.readDataToEndOfFile()), order.area.count == 4 else { exit(1) }
        // Without a connection it would wait for much longer.
        DispatchQueue.global().asyncAfter(deadline: .now() + 12) { exit(1) }
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: order.area[0], longitude: order.area[1]), span: MKCoordinateSpan(latitudeDelta: order.area[2], longitudeDelta: order.area[3]))
        (options.size, options.appearance) = (CGSize(width: order.width, height: order.height), NSAppearance(named: .darkAqua))
        let look = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        look.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = look
        let snapshotter = MKMapSnapshotter(options: options)
        snapshotter.start { shot, _ in
            guard let shot, let bitmap = shot.image.cgImage(forProposedRect: nil, context: nil, hints: nil), let image = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:]) else { exit(1) }
            // It counts from the bottom on a Mac.
            let points = order.spots.map { place in let point = shot.point(for: CLLocationCoordinate2D(latitude: place[0], longitude: place[1])); return [point.x, order.height - point.y] }
            guard let answer = try? JSONEncoder().encode(Made(image: image, points: points)) else { exit(1) }
            FileHandle.standardOutput.write(answer)
            exit(0)
        }
        withExtendedLifetime(snapshotter) { RunLoop.main.run() }
        exit(0)
    }
}
