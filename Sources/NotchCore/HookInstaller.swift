import Foundation

/// Adds and removes the app's hooks in Claude Code's user settings, leaving everything else alone.
public struct HookInstaller {
    public enum Failure: LocalizedError {
        case unreadableSettings(String)
        public var errorDescription: String? {
            switch self {
            case .unreadableSettings(let path): return "\(path) isn't valid JSON, so it was left unchanged."
            }
        }
    }

    static let marker = "# notch-app-hook"
    let settings: URL
    let executable: String

    public init(executable: String, settings: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/settings.json")) {
        self.executable = executable
        // Settings are often a symlink into a dotfiles repo; write to the real file.
        self.settings = settings.resolvingSymlinksInPath()
    }

    /// Never fails and never prints, so a moved or deleted app can't disturb a session.
    var command: String {
        let quoted = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "\(quoted) hook >/dev/null 2>&1 || true \(Self.marker)"
    }

    public var isInstalled: Bool {
        guard let hooks = (try? load())?["hooks"] as? [String: Any] else { return false }
        return HookEvent.names.allSatisfy { name in
            Self.groups(hooks[name]).contains { group in
                Self.handlers(group).contains { $0["command"] as? String == command }
            }
        }
    }

    public func install() throws {
        try rewrite { hooks in
            for name in HookEvent.names {
                guard hooks[name] == nil || hooks[name] is [Any] else {
                    throw Failure.unreadableSettings(settings.path)
                }
                let handler: [String: Any] = ["type": "command", "command": command, "timeout": 5]
                hooks[name] = (hooks[name] as? [Any] ?? []) + [["hooks": [handler]] as [String: Any]]
            }
        }
    }

    public func uninstall() throws {
        try rewrite { _ in }
    }

    /// Strips our old entries, lets `edit` add new ones, and saves, keeping one backup.
    private func rewrite(_ edit: (inout [String: Any]) throws -> Void) throws {
        var root = try load()
        guard root["hooks"] == nil || root["hooks"] is [String: Any] else {
            throw Failure.unreadableSettings(settings.path)
        }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for (name, value) in hooks {
            guard let groups = value as? [Any] else { continue }
            let kept: [Any] = groups.compactMap { entry -> Any? in
                guard var group = entry as? [String: Any], let handlers = group["hooks"] as? [Any] else { return entry }
                let others = handlers.filter {
                    (($0 as? [String: Any])?["command"] as? String)?.hasSuffix(Self.marker) != true
                }
                if others.count == handlers.count { return entry }
                if others.isEmpty { return nil }
                group["hooks"] = others
                return group
            }
            hooks[name] = kept.isEmpty && !groups.isEmpty ? nil : kept
        }
        try edit(&hooks)
        root["hooks"] = hooks.isEmpty ? nil : hooks

        let data = try JSONSerialization.data(withJSONObject: root,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let manager = FileManager.default
        try manager.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        let mode = (try? manager.attributesOfItem(atPath: settings.path))?[.posixPermissions]
        if let old = try? Data(contentsOf: settings) {
            let backup = settings.appendingPathExtension("notch-backup")
            try old.write(to: backup, options: .atomic)
            if let mode { try? manager.setAttributes([.posixPermissions: mode], ofItemAtPath: backup.path) }
        }
        try data.write(to: settings, options: .atomic)
        if let mode { try? manager.setAttributes([.posixPermissions: mode], ofItemAtPath: settings.path) }
    }

    private func load() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: settings.path) else { return [:] }
        let data = try Data(contentsOf: settings)
        if data.isEmpty { return [:] }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.unreadableSettings(settings.path)
        }
        return root
    }

    private static func groups(_ value: Any?) -> [[String: Any]] {
        (value as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }

    private static func handlers(_ group: [String: Any]) -> [[String: Any]] {
        groups(group["hooks"])
    }
}
