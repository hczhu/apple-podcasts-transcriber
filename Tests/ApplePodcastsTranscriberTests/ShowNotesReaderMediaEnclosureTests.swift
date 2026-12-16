import SQLite3
import XCTest
@testable import ApplePodcastsTranscriberCore

/// Covers the library layout Podcasts migrated to in late 2026, where the audio
/// URL lives in ZMTMEDIAENCLOSURE and the description in ZMTEPISODEDESCRIPTION.
final class ShowNotesReaderMediaEnclosureTests: XCTestCase {
    private var libraryURL: URL!

    override func setUpWithError() throws {
        libraryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("show-notes-enclosure-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: libraryURL.appendingPathComponent("Documents"),
            withIntermediateDirectories: true
        )
        try makeLibraryDatabase()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: libraryURL)
    }

    func testMatchesEpisodeByMediaEnclosureLocalURL() {
        let notes = showNotes(fileName: "E19B353A-0490.mp3", episodeName: "E19B353A-0490.mp3")

        XCTAssertEqual(notes?.podcastTitle, "科技聽IC")
        XCTAssertEqual(notes?.episodeTitle, "聯發科內部變天？")
        XCTAssertEqual(notes?.itemDescription, "一張Google TPU大單。")
    }

    func testFallsBackToHTMLDescriptionWhenPlainTextIsMissing() {
        let notes = showNotes(fileName: "html-only.mp3", episodeName: "no match")
        XCTAssertEqual(notes?.itemDescription, "<p>Only markup here.</p>")
    }

    func testFallsBackToExactEpisodeTitle() {
        let notes = showNotes(fileName: "not-in-library.mp3", episodeName: "SAP CTO on Enterprise AI")
        XCTAssertEqual(notes?.podcastTitle, "Tech Disruptors")
    }

    func testDoesNotMatchFileNameThatIsOnlyASuffix() {
        XCTAssertNil(showNotes(fileName: "0490.mp3", episodeName: "no match"))
    }

    // MARK: - Helpers

    private func showNotes(fileName: String, episodeName: String) -> ShowNotes? {
        let episode = PodcastEpisode(
            audioFile: AudioFile(
                url: URL(fileURLWithPath: "/tmp/Library/Cache").appendingPathComponent(fileName),
                byteSize: 0
            ),
            episodeName: episodeName,
            episodeDate: nil
        )

        return MTLibraryShowNotesReader().showNotes(for: episode, libraryURL: libraryURL)
    }

    private func makeLibraryDatabase() throws {
        let path = AppDefaults.libraryDatabaseURL(libraryRoot: libraryURL).path
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &database), SQLITE_OK)
        defer { sqlite3_close(database) }

        let statements = """
        CREATE TABLE ZMTPODCAST (Z_PK INTEGER PRIMARY KEY, ZTITLE VARCHAR);
        CREATE TABLE ZMTEPISODE (
            Z_PK INTEGER PRIMARY KEY, ZPODCAST INTEGER, ZTITLE VARCHAR,
            ZCURRENTMEDIAENCLOSURE INTEGER, ZDESCRIPTIONOBJECT INTEGER, ZPUBDATE TIMESTAMP
        );
        CREATE TABLE ZMTMEDIAENCLOSURE (Z_PK INTEGER PRIMARY KEY, ZEPISODE INTEGER, ZLOCALURL VARCHAR);
        CREATE TABLE ZMTEPISODEDESCRIPTION (
            Z_PK INTEGER PRIMARY KEY, ZEPISODE INTEGER, ZPLAINTEXT VARCHAR, ZTEXT VARCHAR
        );
        INSERT INTO ZMTPODCAST VALUES (1, '科技聽IC'), (2, 'Tech Disruptors');
        INSERT INTO ZMTEPISODE VALUES (1, 1, '聯發科內部變天？', 10, 20, 1);
        INSERT INTO ZMTEPISODE VALUES (2, 2, 'HTML Only', 11, 21, 2);
        INSERT INTO ZMTEPISODE VALUES (3, 2, 'SAP CTO on Enterprise AI', NULL, 22, 3);
        INSERT INTO ZMTMEDIAENCLOSURE VALUES
            (10, 1, 'file:///Users/x/Library/Cache/E19B353A-0490.mp3'),
            (11, 2, 'file:///Users/x/Library/Cache/html-only.mp3');
        INSERT INTO ZMTEPISODEDESCRIPTION VALUES
            (20, 1, '一張Google TPU大單。', '<p>一張Google TPU大單。</p>'),
            (21, 2, NULL, '<p>Only markup here.</p>'),
            (22, 3, 'Where AI disrupts enterprise software.', NULL);
        """

        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(database, statements, nil, nil, &error), SQLITE_OK)
        if let error { sqlite3_free(error) }
    }
}
