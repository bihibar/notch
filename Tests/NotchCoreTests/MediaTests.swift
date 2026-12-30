import XCTest
@testable import NotchCore

final class MediaTests: XCTestCase {
    func testReadsTheHelpersAnswer() throws {
        let line = #"{"players":[{"player":7,"title":"Song","artist":"Band","app":"com.spotify.client","isPlaying":true,"isFirst":false,"song":"a"},{"player":8,"title":"Radio","isPlaying":false,"isFirst":true},{"player":9,"title":""}]}"#
        guard case .players(let players) = MediaNews(line: Data(line.utf8)) else { return XCTFail() }
        XCTAssertEqual(players.map(\.id), [7, 8])
        XCTAssertEqual(players[0].track, MediaTrack(title: "Song", artist: "Band", app: "com.spotify.client", isPlaying: true))
        // Only the current player takes commands, and the ones that can be scripted.
        XCTAssertTrue(players[0].isControllable && players[1].isControllable)
        XCTAssertFalse(MediaPlayer(id: 1, track: MediaTrack(title: "Video", app: "com.google.Chrome")).isControllable)
        XCTAssertEqual(MediaNews(line: Data(#"{"player":7,"song":"a","art":"AQID"}"#.utf8)), .art(player: 7, song: "a", Data([1, 2, 3])))
        XCTAssertEqual(MediaNews(line: Data(#"{"players":[]}"#.utf8)), .players([]))
        for nothing in ["", "{}", "Can't load the library"] { XCTAssertNil(MediaNews(line: Data(nothing.utf8)), nothing) }
    }

    func testSoundTabs() throws {
        XCTAssertNil(SoundTab(label: "Inbox - Gmail"))
        let tab = try XCTUnwrap(SoundTab(label: "(3) Song (Live) - YouTube – Audio playing"))
        XCTAssertEqual(tab.title, "Song (Live)")
        XCTAssertEqual(tab.site, "YouTube")
        XCTAssertTrue(tab.isSame(as: MediaTrack(title: "Song (Live)")))
        XCTAssertFalse(tab.isSame(as: MediaTrack(title: "Another")))
        XCTAssertNil(try XCTUnwrap(SoundTab(label: "Radio - Audio playing")).site)
    }

    func testName() throws {
        func name(_ title: String, _ artist: String) throws -> String {
            MediaTrack(title: title, artist: artist).name
        }
        XCTAssertEqual(try name("The Band - Song (Live)", "The Band"), "Song (Live)")
        XCTAssertEqual(try name("Daft Punk - The Game of Love", "DaftPunkVEVO"), "The Game of Love")
        XCTAssertEqual(try name("Someone Else - Song", "The Band"), "Someone Else - Song")
        XCTAssertEqual(try name("Song", "The Band"), "Song")
        XCTAssertEqual(try name("The Band - ", "The Band"), "The Band - ")
        XCTAssertEqual(try name("The Band", ""), "The Band")
    }
}
