import Foundation

/// Picks a human-readable episode title for display and transcript file names.
///
/// Downloaded audio often carries no usable title: many feeds ship files without
/// an ID3 title, and Spotlight then reports the opaque cache file name
/// (`6F3B5D3A-….mp3`). The Podcasts library knows the real title, and when even
/// that is missing the show notes usually open with a sentence that works as one.
public enum EpisodeTitleResolver {
    /// Long enough for a descriptive sentence, short enough for a file name.
    /// CJK characters count double because they render twice as wide.
    public static let maxDerivedTitleWidth = 100

    private static let audioExtensions = ["m4a", "mp3", "wav", "aac", "mp4"]

    /// Resolution order: library episode title, then the embedded metadata title,
    /// then a title derived from the show notes, then the audio file name.
    public static func title(
        metadataTitle: String,
        audioFile: AudioFile,
        showNotes: ShowNotes?
    ) -> String {
        if let libraryTitle = showNotes?.episodeTitle.map(collapsedWhitespace),
           isHumanReadable(libraryTitle, audioFile: audioFile) {
            return libraryTitle
        }

        let metadataTitle = collapsedWhitespace(metadataTitle)
        if isHumanReadable(metadataTitle, audioFile: audioFile) {
            return metadataTitle
        }

        if let description = showNotes?.itemDescription,
           let derived = title(fromDescription: description) {
            return derived
        }

        return audioFile.fallbackEpisodeName
    }

    /// Rejects titles that are really file names or identifiers: they contain the
    /// audio file's name, a UUID, a long hex hash, or an audio file extension.
    public static func isHumanReadable(_ title: String, audioFile: AudioFile) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.rangeOfCharacter(from: .letters) != nil else { return false }

        let fileStem = audioFile.fallbackEpisodeName
        if fileStem.count >= 8, trimmed.localizedCaseInsensitiveContains(fileStem) {
            return false
        }

        let machinePatterns = [
            #"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"#,
            #"(?<![0-9a-z])(?=[0-9a-f]*[0-9])[0-9a-f]{16,}(?![0-9a-z])"#,
            #"\.(?:\#(audioExtensions.joined(separator: "|")))$"#
        ]

        for pattern in machinePatterns
        where trimmed.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return false
        }

        // "A16Z_PatGelsingerXPlayground_M": an underscore-joined token is a slug.
        if trimmed.contains("_"), trimmed.rangeOfCharacter(from: .whitespaces) == nil {
            return false
        }

        return true
    }

    /// Takes the first sentence of the first substantive line of the show notes,
    /// skipping boilerplate: subscription plugs, sponsor reads, guest lists,
    /// chapter timestamps, and headings like "Show Notes".
    public static func title(fromDescription description: String) -> String? {
        for rawLine in lines(of: description) where !isBoilerplate(rawLine) {
            let line = TranscriptionPromptBuilder.plainText(rawLine)
            guard !isBoilerplate(line),
                  line.unicodeScalars.filter(CharacterSet.letters.contains).count >= 8 else { continue }

            let sentence = firstSentence(of: line)
            guard isSubstantive(sentence) else { continue }

            let title = truncated(sentence, maxWidth: maxDerivedTitleWidth)
            if !title.isEmpty { return title }
        }

        return nil
    }

    private static let boilerplatePatterns = [
        // Links, bare domains ("omnystudio.com/listener"), and email addresses.
        #"https?://|www\.|\S@\S"#,
        #"\b[a-z0-9-]+\.(?:com|fm|io|co|net|org|ai|ly|me|tv|app|show|link)(?:/|\b)"#,
        // Chapter markers: "(0:00) Intro", "00:12:30 - Topic".
        #"^\s*[\[(]?\d{1,2}:\d{2}"#,
        // Line-leading labels for guest lists and sponsor reads.
        #"^\s*(?:featuring|guests?|hosts?|sponsors?|timestamps|chapters|credits)\b"#,
        #"ad choices|privacy (?:information|policy)|brought to you by|sponsored by|subscribe|follow us|show notes"#
    ]

    private static func isBoilerplate(_ line: String) -> Bool {
        boilerplatePatterns.contains {
            line.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    /// A Latin sentence needs a few words to describe anything; CJK text has
    /// no spaces, so the letter-count guard above already covers it.
    private static func isSubstantive(_ sentence: String) -> Bool {
        if sentence.contains(where: isWide) { return true }
        return sentence.split(whereSeparator: \.isWhitespace).count >= 4
    }

    // MARK: - Helpers

    private static let cjkTerminators: Set<Character> = ["。", "！", "？"]
    private static let latinTerminators: Set<Character> = [".", "!", "?"]

    /// Splits on line breaks, treating HTML paragraph and break tags as breaks so
    /// that `ZTEXT` markup splits the same way as the plain-text description.
    private static func lines(of description: String) -> [String] {
        description
            .replacingOccurrences(
                of: #"<\s*(?:br|/p|/div|/li|/h[1-6])\s*/?\s*>"#,
                with: "\n",
                options: [.regularExpression, .caseInsensitive]
            )
            .components(separatedBy: .newlines)
    }

    /// A Latin terminator only ends a sentence when followed by whitespace, so
    /// "3.5" and "OpenAI.com" stay intact; CJK terminators always end one.
    private static func firstSentence(of line: String) -> String {
        var index = line.startIndex

        while index < line.endIndex {
            let character = line[index]
            let next = line.index(after: index)

            if cjkTerminators.contains(character)
                || (latinTerminators.contains(character) && (next == line.endIndex || line[next].isWhitespace)) {
                return trimmedSentence(String(line[..<index]))
            }

            index = next
        }

        return trimmedSentence(line)
    }

    private static func trimmedSentence(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespaces)
        while let last = result.last, last.isWhitespace || trailingPunctuation.contains(last) {
            result.removeLast()
        }
        return result
    }

    private static let trailingPunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", "-", "–", "—", "…", "。", "，", "；", "：", "！", "？", "、"]

    private static func truncated(_ text: String, maxWidth: Int) -> String {
        var width = 0
        var end = text.startIndex

        for index in text.indices {
            width += isWide(text[index]) ? 2 : 1
            if width > maxWidth { break }
            end = text.index(after: index)
        }

        guard end < text.endIndex else { return text }

        var kept = String(text[..<end])
        if !isWide(text[end]), let space = kept.lastIndex(of: " "),
           kept.distance(from: kept.startIndex, to: space) >= kept.count / 2 {
            kept = String(kept[..<space])
        }

        return trimmedSentence(kept) + "…"
    }

    private static func isWide(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60, 0xFFE0...0xFFE6:
            return true
        default:
            return false
        }
    }

    private static func collapsedWhitespace(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
