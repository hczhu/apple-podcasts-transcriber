import Foundation

public struct TranscriptStore {
    public let outputDirectory: URL

    private let fileManager: FileManager

    public init(
        outputDirectory: URL = AppDefaults.transcriptOutputDirectory,
        fileManager: FileManager = .default
    ) {
        self.outputDirectory = outputDirectory
        self.fileManager = fileManager
    }

    public func transcriptURL(for episodeName: String, date: String?) -> URL {
        outputDirectory.appendingPathComponent(Self.safeFilename(for: episodeName, date: date))
    }

    public func transcriptExists(for episodeName: String, date: String?) -> Bool {
        fileManager.fileExists(atPath: transcriptURL(for: episodeName, date: date).path)
    }

    @discardableResult
    public func write(_ text: String, for episodeName: String, date: String?) throws -> URL {
        try fileManager.createDirectory(
            at: outputDirectory,
            withIntermediateDirectories: true
        )

        let outputURL = transcriptURL(for: episodeName, date: date)
        try text.write(to: outputURL, atomically: true, encoding: .utf8)
        return outputURL
    }

    public static func safeFilename(for episodeName: String, date: String?) -> String {
        var name = episodeName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        if name.isEmpty {
            name = "Untitled Episode"
        }

        let invalidScalars = CharacterSet(charactersIn: "/:\\?%*|\"<>")
            .union(.controlCharacters)

        let sanitizedScalars = name.unicodeScalars.map { scalar -> Character in
            invalidScalars.contains(scalar) ? "-" : Character(scalar)
        }

        let sanitized = String(sanitizedScalars)
            .replacingOccurrences(of: "--+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))

        let prefix = date.map { "\($0) - " } ?? ""
        let suffix = ".txt"
        let titleBudget = maxFilenameBytes - prefix.utf8.count - suffix.utf8.count
        let title = truncated(sanitized.isEmpty ? "Untitled Episode" : sanitized, maxBytes: titleBudget)

        return prefix + title + suffix
    }

    /// APFS caps a file name at 255 UTF-8 bytes. Stay well under it so feed
    /// titles that pack in guest lists (20VC runs ~250 characters) still fit,
    /// along with the temporary name used for the atomic write.
    static let maxFilenameBytes = 200

    private static func truncated(_ title: String, maxBytes: Int) -> String {
        guard title.utf8.count > maxBytes else { return title }

        let ellipsis = "…"
        var result = ""
        for character in title {
            if result.utf8.count + character.utf8.count + ellipsis.utf8.count > maxBytes { break }
            result.append(character)
        }

        return result.trimmingCharacters(in: CharacterSet(charactersIn: " -.")) + ellipsis
    }
}
