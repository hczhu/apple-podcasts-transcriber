import Foundation
import SQLite3

public struct ShowNotes: Equatable {
    public let podcastTitle: String?
    public let episodeTitle: String?
    public let itemDescription: String?

    public init(podcastTitle: String?, episodeTitle: String?, itemDescription: String?) {
        self.podcastTitle = podcastTitle
        self.episodeTitle = episodeTitle
        self.itemDescription = itemDescription
    }

    public var isEmpty: Bool {
        podcastTitle == nil && episodeTitle == nil && itemDescription == nil
    }
}

public protocol ShowNotesReading {
    func showNotes(for episode: PodcastEpisode, libraryURL: URL) -> ShowNotes?
}

/// Reads episode show notes from the Apple Podcasts Core Data store
/// (`<library>/Documents/MTLibrary.sqlite`). The store keeps an episode row
/// after its audio file is deleted, so lookups still work post-transcription.
public struct MTLibraryShowNotesReader: ShowNotesReading {
    private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    public func showNotes(for episode: PodcastEpisode, libraryURL: URL) -> ShowNotes? {
        let databaseURL = AppDefaults.libraryDatabaseURL(libraryRoot: libraryURL)
        guard fileManager.fileExists(atPath: databaseURL.path) else { return nil }
        guard let database = open(databaseURL) else { return nil }
        defer { sqlite3_close(database) }

        guard let schema = LibrarySchema.detect(in: database) else { return nil }

        // The library stores the percent-encoded file:// URL of the downloaded audio.
        let fileName = episode.audioFile.url.lastPathComponent
        let encodedFileName = fileName
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName

        if let notes = query(database, sql: schema.assetURLQuery, argument: "%/\(encodedFileName)") {
            return notes
        }

        if let notes = query(database, sql: schema.titleQuery, argument: episode.episodeName) {
            return notes
        }

        // Feeds often prefix the ID3 title with the show name ("Show: Episode"),
        // so fall back to the longest stored title the episode name ends with.
        return query(database, sql: schema.titleSuffixQuery, argument: episode.episodeName)
    }

    /// Podcasts moved the audio URL and description off `ZMTEPISODE` into
    /// `ZMTMEDIAENCLOSURE` and `ZMTEPISODEDESCRIPTION` in its late-2026 library
    /// migration. Both layouts are supported because the migration runs per Mac.
    struct LibrarySchema {
        let selectClause: String
        let assetURLCondition: String
        let plainDescriptionColumn: String

        static let legacy = LibrarySchema(
            selectClause: """
            SELECT p.ZTITLE, e.ZTITLE, e.ZITEMDESCRIPTIONWITHOUTHTML, e.ZITEMDESCRIPTION
            FROM ZMTEPISODE e
            LEFT JOIN ZMTPODCAST p ON p.Z_PK = e.ZPODCAST
            """,
            assetURLCondition: "e.ZASSETURL LIKE ?1",
            plainDescriptionColumn: "e.ZITEMDESCRIPTIONWITHOUTHTML"
        )

        static let mediaEnclosure = LibrarySchema(
            selectClause: """
            SELECT p.ZTITLE, e.ZTITLE, d.ZPLAINTEXT, d.ZTEXT
            FROM ZMTEPISODE e
            LEFT JOIN ZMTPODCAST p ON p.Z_PK = e.ZPODCAST
            LEFT JOIN ZMTEPISODEDESCRIPTION d ON d.Z_PK = e.ZDESCRIPTIONOBJECT
            """,
            assetURLCondition: """
            EXISTS (SELECT 1 FROM ZMTMEDIAENCLOSURE m WHERE m.ZEPISODE = e.Z_PK AND m.ZLOCALURL LIKE ?1)
            """,
            plainDescriptionColumn: "d.ZPLAINTEXT"
        )

        static func detect(in database: OpaquePointer) -> LibrarySchema? {
            let columns = columnNames(of: "ZMTEPISODE", in: database)
            if columns.contains("ZASSETURL") { return .legacy }
            if columns.contains("ZCURRENTMEDIAENCLOSURE") { return .mediaEnclosure }
            return nil
        }

        var assetURLQuery: String {
            selectClause + "\nWHERE \(assetURLCondition)\nLIMIT 1"
        }

        var titleQuery: String {
            selectClause + """

            WHERE e.ZTITLE = ?1 COLLATE NOCASE
            ORDER BY (\(plainDescriptionColumn) IS NULL), e.ZPUBDATE DESC
            LIMIT 1
            """
        }

        /// The length guard keeps very short stored titles from matching by accident.
        var titleSuffixQuery: String {
            selectClause + """

            WHERE length(e.ZTITLE) >= 8 AND ?1 LIKE '%' || e.ZTITLE
            ORDER BY (\(plainDescriptionColumn) IS NULL), length(e.ZTITLE) DESC, e.ZPUBDATE DESC
            LIMIT 1
            """
        }

        private static func columnNames(of table: String, in database: OpaquePointer) -> Set<String> {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, "PRAGMA table_info(\(table))", -1, &statement, nil) == SQLITE_OK else {
                return []
            }
            defer { sqlite3_finalize(statement) }

            var names: Set<String> = []
            while sqlite3_step(statement) == SQLITE_ROW {
                if let name = sqlite3_column_text(statement, 1) {
                    names.insert(String(cString: name))
                }
            }
            return names
        }
    }

    /// Opens the store read-only. Podcasts keeps it in WAL mode and may hold a
    /// lock, so fall back to `immutable=1`, which ignores the -wal/-shm sidecars.
    private func open(_ databaseURL: URL) -> OpaquePointer? {
        let path = databaseURL.path
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? databaseURL.path

        for parameters in ["mode=ro", "mode=ro&immutable=1"] {
            var handle: OpaquePointer?
            let status = sqlite3_open_v2(
                "file:\(path)?\(parameters)",
                &handle,
                SQLITE_OPEN_READONLY | SQLITE_OPEN_URI,
                nil
            )

            if status == SQLITE_OK, handle != nil {
                return handle
            }

            if let handle { sqlite3_close(handle) }
        }

        return nil
    }

    private func query(_ database: OpaquePointer, sql: String, argument: String) -> ShowNotes? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, argument, -1, transient)

        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }

        let notes = ShowNotes(
            podcastTitle: text(statement, 0),
            episodeTitle: text(statement, 1),
            itemDescription: text(statement, 2) ?? text(statement, 3)
        )

        return notes.isEmpty ? nil : notes
    }

    private func text(_ statement: OpaquePointer?, _ column: Int32) -> String? {
        guard let value = sqlite3_column_text(statement, column) else { return nil }
        let string = String(cString: value).trimmingCharacters(in: .whitespacesAndNewlines)
        return string.isEmpty ? nil : string
    }
}
