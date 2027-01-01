import Foundation

/// The two parts inside the app that macOS runs on their own. In a downloaded app every file is marked as downloaded, and macOS can hold
/// such a part back even once the user has allowed the app. Notch then uses its own copy, which isn't marked.
enum BundledPart {
    static let media = ready("Frameworks/NotchMedia.dylib"), calls = ready("Helpers/NotchCalls")

    private static func ready(_ name: String) -> String? {
        let file = Bundle.main.bundleURL.appendingPathComponent("Contents/" + name)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Notch/parts", isDirectory: true)
        return usable(file, folder: folder)
    }

    static func usable(_ file: URL, folder: URL) -> String {
        guard getxattr(file.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0 else { return file.path }
        let copy = folder.appendingPathComponent(file.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Written as new, since a copied file takes the mark along. Always the one that belongs to this version.
            try Data(contentsOf: file, options: .mappedIfSafe).write(to: copy, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copy.path)
            return copy.path
        } catch { return file.path }
    }
}
