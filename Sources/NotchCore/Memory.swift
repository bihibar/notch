import Foundation

/// What the assistant knows about the user between conversations, and their notes. Plain Markdown files the user can read and edit.
public struct Memory: Sendable {
    public let directory: URL
    private var factsFile: URL { directory.appendingPathComponent("memory.md") }
    private var notesFolder: URL { directory.appendingPathComponent("notes", isDirectory: true) }

    public init(directory: URL) { self.directory = directory }

    // MARK: Facts

    public func facts() -> [String] {
        ((try? String(contentsOf: factsFile, encoding: .utf8)) ?? "").split(separator: "\n")
            .filter { $0.hasPrefix("- ") }.map { $0.dropFirst(2).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    @discardableResult public func remember(_ fact: String) throws -> String {
        let fact = Self.line(fact)
        guard !fact.isEmpty else { throw ToolError("There's nothing to remember.") }
        guard !AppRules.isSecret(fact) else { throw ToolError("Passwords and card numbers aren't kept. The user should use a password manager.") }
        var all = facts()
        guard !all.contains(where: { $0.caseInsensitiveCompare(fact) == .orderedSame }) else { return "Already remembered." }
        all.append(fact)
        try save(all)
        return "Remembered."
    }

    public func forget(_ words: String) throws -> String {
        let wanted = Self.words(words), all = facts()
        let gone = wanted.isEmpty ? [] : all.filter { wanted.isSubset(of: Self.words($0)) }
        guard !gone.isEmpty else { throw ToolError("Nothing remembered matches that. Remembered: " + (all.isEmpty ? "nothing" : all.joined(separator: "; "))) }
        guard gone.count <= 3 else { throw ToolError("That matches \(gone.count) things. Be more specific: " + gone.joined(separator: "; ")) }
        try save(all.filter { !gone.contains($0) })
        return "Forgot: " + gone.joined(separator: "; ")
    }

    /// For the start of a conversation. The newest facts win when there are too many.
    public func summary(limit: Int = 4000) -> String {
        var size = 0
        return facts().reversed().prefix { size += $0.count + 3; return size <= limit }.reversed().map { "- \($0)" }.joined(separator: "\n")
    }

    private func save(_ facts: [String]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let text = "# What Notch remembers\n\nEdit or delete lines freely.\n\n" + facts.map { "- \($0)\n" }.joined()
        try Data(text.utf8).write(to: factsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: factsFile.path)
    }

    // MARK: Notes

    /// Adds to the note with this title, or starts it.
    public func note(_ text: String, title: String?, now: Date = Date()) throws -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ToolError("The note is empty.") }
        let day = now.formatted(.iso8601.year().month().day()), name = Self.fileName(title ?? "") ?? "Notes \(day)"
        try FileManager.default.createDirectory(at: notesFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let existing = noteNames().first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name
        let file = notesFolder.appendingPathComponent(existing + ".md")
        let old = (try? String(contentsOf: file, encoding: .utf8)) ?? "# \(existing)\n"
        try Data((old + "\n\(text)\n").utf8).write(to: file, options: .atomic)
        return "Saved to the note “\(existing)”."
    }

    public func noteNames() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(at: notesFolder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "md" }.map { $0.deletingPathExtension().lastPathComponent }.sorted()
    }

    /// Notes with all these words, or the list of notes.
    public func findNotes(_ query: String?) -> String {
        let names = noteNames(), wanted = Self.words(query ?? "")
        guard !names.isEmpty else { return "No notes yet." }
        guard !wanted.isEmpty else { return names.joined(separator: "\n") }
        let found = names.compactMap { name -> String? in
            guard let text = try? String(contentsOf: notesFolder.appendingPathComponent(name + ".md"), encoding: .utf8) else { return nil }
            return wanted.isSubset(of: Self.words(name + " " + text)) ? String(text.prefix(3000)) : nil
        }
        return found.isEmpty ? "No note has that. Notes: " + names.joined(separator: ", ") : found.prefix(3).joined(separator: "\n\n")
    }

    // MARK: Text

    private static func line(_ text: String) -> String { String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(300)) }
    private static func words(_ text: String) -> Set<String> { Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)) }

    /// A title can't point outside the notes folder.
    static func fileName(_ title: String) -> String? {
        let name = String(line(title).filter { $0.isLetter || $0.isNumber || " -_&'".contains($0) }.prefix(60)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }
}
