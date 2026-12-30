import Foundation

/// Sessions on disk, one JSON file each. Hooks write them; the app reads them.
public struct SessionStore: Sendable {
    public let directory: URL

    public init(directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".notch/sessions", isDirectory: true)) {
        self.directory = directory
    }

    /// Applies one hook call. Agents run tools in parallel, so several hooks can arrive at once.
    public func apply(_ event: HookEvent, pid: Int32?, now: Date = Date()) throws {
        try prepare()
        let lock = open(directory.appendingPathComponent(".lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(lock) } // also releases the lock
        flock(lock, LOCK_EX)

        let file = self.file(for: event.sessionID)
        if var next = AgentSession.reduce(read(file), event, now: now) {
            next.pid = pid ?? next.pid
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// All live sessions. Files of sessions that `isAlive` rejects are deleted.
    public func load(now: Date = Date(), isAlive: (Int32) -> Bool) -> [AgentSession] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let session = read(file) else { return nil }
            let expired = now.timeIntervalSince(session.updatedAt) > 24 * 60 * 60
            if expired || session.pid.map({ !isAlive($0) }) == true {
                try? FileManager.default.removeItem(at: file)
                return nil
            }
            return session
        }.sortedForDisplay()
    }

    public func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // The parent also holds the assistant's socket.
        try FileManager.default.setAttributes([.posixPermissions: 0o700],
                                              ofItemAtPath: directory.deletingLastPathComponent().path)
    }

    private func read(_ file: URL) -> AgentSession? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(AgentSession.self, from: $0) }
    }

    private func file(for id: String) -> URL {
        let safe = String(id.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") ? $0 : "_" })
        return directory.appendingPathComponent(safe + ".json")
    }
}
