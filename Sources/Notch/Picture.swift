import AppKit
import ScreenCaptureKit

/// An image on its way to Claude, small enough to be cheap and large enough to read.
struct Picture: Identifiable, Equatable {
    let id = UUID()
    let jpeg: Data
    let preview: NSImage

    static func == (a: Picture, b: Picture) -> Bool { a.id == b.id }

    /// Decoded once, at the size that's needed. A photo at full size would take a hundred times the memory.
    private static func load(_ source: CGImageSource?, longSide: Int) -> CGImage? {
        guard let source else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longSide, kCGImageSourceShouldCache: false,
        ] as CFDictionary)
    }

    /// Claude's cost for an image grows with its area, up to about 1500 pixels on the long side.
    init?(_ image: CGImage, longSide: CGFloat = 1400) {
        let scale = min(1, longSide / CGFloat(max(image.width, image.height)))
        let width = max(1, Int(CGFloat(image.width) * scale)), height = max(1, Int(CGFloat(image.height) * scale))
        // Each copy of the pixels is several megabytes, so there's only one, and only when something has to change.
        let data = autoreleasepool { () -> Data? in
            var final = image
            if scale < 1 || ![.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo) {
                guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
                context.interpolationQuality = .high
                context.setFillColor(.white)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                guard let small = context.makeImage() else { return nil }
                final = small
            }
            let data = NSMutableData()
            guard let output = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(output, final, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
            return CGImageDestinationFinalize(output) ? data as Data : nil
        }
        guard let data, let shown = Self.load(CGImageSourceCreateWithData(data as CFData, nil), longSide: 440) else { return nil }
        jpeg = data
        preview = NSImage(cgImage: shown, size: NSSize(width: width, height: height))
    }

    init?(file: URL) {
        guard let image = Self.load(CGImageSourceCreateWithURL(file as CFURL, nil), longSide: 1400) else { return nil }
        self.init(image)
    }

    init?(data: Data) {
        guard let image = Self.load(CGImageSourceCreateWithData(data as CFData, nil), longSide: 1400) else { return nil }
        self.init(image)
    }

    /// Images copied to the clipboard, unless it's really text.
    static func pasted() -> [Picture] {
        let board = NSPasteboard.general
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).compactMap(Picture.init(file:))
        if !files.isEmpty { return files }
        guard board.string(forType: .string) == nil else { return [] }
        return [NSPasteboard.PasteboardType.png, .tiff].lazy.compactMap { board.data(forType: $0) }.compactMap(Picture.init(data:)).prefix(1).map { $0 }
    }

    /// The screen the pointer is on, without Notch in it.
    @MainActor static func screen() async throws -> Picture {
        guard Permission.screen.isGranted else { throw MissingPermission(permission: .screen) }
        let pointer = NSEvent.mouseLocation
        let number = (NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main)?
            .deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == number }) ?? content.displays.first else { throw MissingPermission(permission: .screen) }
            let own = content.applications.filter { $0.processID == getpid() }
            let settings = SCStreamConfiguration()
            let scale = min(2, 1600 / Double(max(display.width, display.height)))
            settings.width = Int(Double(display.width) * scale)
            settings.height = Int(Double(display.height) * scale)
            settings.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(display: display, excludingApplications: own, exceptingWindows: []), configuration: settings)
            guard let picture = Picture(image, longSide: 1568) else { throw ToolErrorText("The screenshot couldn't be read.") }
            return picture
        } catch let error as ToolErrorText { throw error } catch { throw MissingPermission(permission: .screen) }
    }
}

struct MissingPermission: Error { let permission: Permission }

struct ToolErrorText: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
