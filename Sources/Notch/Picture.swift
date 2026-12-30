import AppKit
import ScreenCaptureKit

/// An image on its way to Claude, small enough to be cheap and large enough to read.
struct Picture: Identifiable, Equatable {
    let id = UUID()
    let jpeg: Data
    let preview: NSImage

    static func == (a: Picture, b: Picture) -> Bool { a.id == b.id }

    /// Claude's cost for an image grows with its area, up to about 1500 pixels on the long side.
    init?(_ image: CGImage, longSide: CGFloat = 1400) {
        let scale = min(1, longSide / CGFloat(max(image.width, image.height)))
        let width = max(1, Int(CGFloat(image.width) * scale)), height = max(1, Int(CGFloat(image.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let small = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: small).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { return nil }
        jpeg = data
        preview = NSImage(cgImage: small, size: NSSize(width: width, height: height))
    }

    init?(file: URL) {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        self.init(image)
    }

    init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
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
        let denied = "To see the screen, turn on Notch in System Settings > Privacy & Security > Screen & System Audio Recording, then try again."
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else { throw ToolErrorText(denied) }
        let pointer = NSEvent.mouseLocation
        let number = (NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main)?
            .deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == number }) ?? content.displays.first else { throw ToolErrorText(denied) }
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
        } catch let error as ToolErrorText { throw error } catch { throw ToolErrorText(denied) }
    }
}

struct ToolErrorText: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
