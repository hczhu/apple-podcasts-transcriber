import XCTest
@testable import ApplePodcastsTranscriberCore

final class EpisodeTitleResolverTests: XCTestCase {
    private let audioFile = AudioFile(
        url: URL(fileURLWithPath: "/tmp/Cache/6F3B5D3A-3335-4C1F-92CB-051B4A2DC30A.mp3"),
        byteSize: 0
    )

    // MARK: - Resolution order

    func testPrefersLibraryTitleOverMetadataTitle() {
        let title = EpisodeTitleResolver.title(
            metadataTitle: "A16Z_PatGelsingerXPlayground_M",
            audioFile: audioFile,
            showNotes: notes(title: "Pat Gelsinger on the Future of Compute", description: "Ignored.")
        )
        XCTAssertEqual(title, "Pat Gelsinger on the Future of Compute")
    }

    func testUsesReadableMetadataTitleWithoutShowNotes() {
        let title = EpisodeTitleResolver.title(
            metadataTitle: "SAP CTO on Where AI Disrupts Enterprise Software",
            audioFile: audioFile,
            showNotes: nil
        )
        XCTAssertEqual(title, "SAP CTO on Where AI Disrupts Enterprise Software")
    }

    func testDerivesTitleFromShowNotesWhenNoReadableTitleExists() {
        let title = EpisodeTitleResolver.title(
            metadataTitle: "6F3B5D3A-3335-4C1F-92CB-051B4A2DC30A.mp3",
            audioFile: audioFile,
            showNotes: notes(title: nil, description: "Jensen Huang explains the AI factory. Then we discuss chips.")
        )
        XCTAssertEqual(title, "Jensen Huang explains the AI factory")
    }

    func testFallsBackToFileNameWhenNothingIsUsable() {
        let title = EpisodeTitleResolver.title(
            metadataTitle: "2026-12-16 21:55:49 +0000\u{0}6F3B5D3A-3335-4C1F-92CB-051B4A2DC30A.mp3",
            audioFile: audioFile,
            showNotes: nil
        )
        XCTAssertEqual(title, "6F3B5D3A-3335-4C1F-92CB-051B4A2DC30A")
    }

    // MARK: - Readability

    func testRejectsMachineGeneratedTitles() {
        let rejected = [
            "6F3B5D3A-3335-4C1F-92CB-051B4A2DC30A.mp3",
            "2026-12-03 03-37-56 +0000-d4549d7479db701615f72144bd5944f2.mp3",
            "d4549d7479db701615f72144bd5944f2",
            "episode-42.m4a",
            "A16Z_PatGelsingerXPlayground_M",
            "2026-12-03"
        ]

        for title in rejected {
            XCTAssertFalse(EpisodeTitleResolver.isHumanReadable(title, audioFile: audioFile), title)
        }
    }

    func testAcceptsOrdinaryTitles() {
        let accepted = [
            "SAP CTO on Where AI Disrupts Enterprise Software",
            "【不具名消息】SEP96：聯發科內部變天？",
            "E250｜mRNA and Moderna",
            "The 2028 GPU Glut Theory"
        ]

        for title in accepted {
            XCTAssertTrue(EpisodeTitleResolver.isHumanReadable(title, audioFile: audioFile), title)
        }
    }

    // MARK: - Derivation from show notes

    func testSkipsLinkAndPromoLinesInShowNotes() {
        let description = """
        ✉️ 掌握前瞻趨勢與科技脈動，立即訂閱 IC之音電子報：https://pse.is/8wpwwx

        一張Google TPU大單，正在改變聯發科的版圖。隨著雲端ASIC營收快速放量。
        """
        XCTAssertEqual(
            EpisodeTitleResolver.title(fromDescription: description),
            "一張Google TPU大單，正在改變聯發科的版圖"
        )
    }

    func testSplitsHTMLDescriptionOnParagraphs() {
        let description = "<p>Follow us at <a href=\"https://x.com/show\">X</a></p><p>Lisa Su on AMD&rsquo;s comeback. More.</p>"
        XCTAssertEqual(EpisodeTitleResolver.title(fromDescription: description), "Lisa Su on AMD\u{2019}s comeback")
    }

    func testKeepsDecimalPointsInsideSentence() {
        XCTAssertEqual(
            EpisodeTitleResolver.title(fromDescription: "Why GPT-5.5 changes coding agents. Plus more."),
            "Why GPT-5.5 changes coding agents"
        )
    }

    func testTruncatesLongSentenceAtWordBoundary() {
        let sentence = String(repeating: "enterprise software ", count: 10) + "ends here"
        let title = EpisodeTitleResolver.title(fromDescription: sentence)

        XCTAssertNotNil(title)
        XCTAssertTrue(title!.hasSuffix("software…") || title!.hasSuffix("enterprise…"), title!)
        XCTAssertLessThanOrEqual(title!.count, EpisodeTitleResolver.maxDerivedTitleWidth + 1)
    }

    func testTruncatesLongCJKSentenceByWidth() {
        let title = EpisodeTitleResolver.title(fromDescription: String(repeating: "聯發科", count: 40))
        XCTAssertEqual(title, String(String(repeating: "聯發科", count: 40).prefix(50)) + "…")
    }

    func testReturnsNilWhenEveryLineIsAPlug() {
        let description = "Subscribe: https://example.com\nContact: host@example.com"
        XCTAssertNil(EpisodeTitleResolver.title(fromDescription: description))
    }

    func testSkipsCommonShowNotesBoilerplate() {
        let description = """
        Show Notes
        Brought to You By
        Featuring: Lisa Shalett, Chief Investment Officer
        (0:00) Intro
        See omnystudio.com/listener for privacy information.
        Clem Delangue is the co-founder and CEO of Hugging Face. He joins us.
        """
        XCTAssertEqual(
            EpisodeTitleResolver.title(fromDescription: description),
            "Clem Delangue is the co-founder and CEO of Hugging Face"
        )
    }

    // MARK: - Helpers

    private func notes(title: String?, description: String?) -> ShowNotes {
        ShowNotes(podcastTitle: "Some Show", episodeTitle: title, itemDescription: description)
    }
}
