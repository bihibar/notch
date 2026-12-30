import XCTest
@testable import NotchCore

final class MediaTests: XCTestCase {
    func testReadsTheHelpersAnswer() throws {
        let track = try XCTUnwrap(MediaTrack(line: Data(#"{"title":"Song","artist":"Band","app":"com.example.player","isPlaying":true,"art":"AQID"}"#.utf8)))
        XCTAssertEqual(track.title, "Song")
        XCTAssertEqual(track.art, Data([1, 2, 3]))
        XCTAssertNil(try XCTUnwrap(MediaTrack(line: Data(#"{"title":"Radio","isPlaying":true}"#.utf8))).artist)
        for nothing in ["", "{}", "Can't load the library", #"{"title":"","isPlaying":false}"#] { XCTAssertNil(MediaTrack(line: Data(nothing.utf8)), nothing) }
    }

    func testName() throws {
        func name(_ title: String, _ artist: String) throws -> String {
            let json = try JSONSerialization.data(withJSONObject: ["title": title, "artist": artist, "isPlaying": true])
            return try XCTUnwrap(MediaTrack(line: json)).name
        }
        XCTAssertEqual(try name("The Band - Song (Live)", "The Band"), "Song (Live)")
        XCTAssertEqual(try name("Daft Punk - The Game of Love", "DaftPunkVEVO"), "The Game of Love")
        XCTAssertEqual(try name("Someone Else - Song", "The Band"), "Someone Else - Song")
        XCTAssertEqual(try name("Song", "The Band"), "Song")
        XCTAssertEqual(try name("The Band - ", "The Band"), "The Band - ")
        XCTAssertEqual(try name("The Band", ""), "The Band")
    }
}
