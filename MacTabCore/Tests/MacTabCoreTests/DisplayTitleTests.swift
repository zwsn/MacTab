import XCTest
@testable import MacTabCore

final class DisplayTitleTests: XCTestCase {
    func testShortTitleUnchanged() {
        XCTAssertEqual(displayTitle("微信"), "微信")
        XCTAssertEqual(displayTitle("12345"), "12345")
    }
    func testLongTitleTruncatedToFourCharsPlusEllipsis() {
        XCTAssertEqual(displayTitle("123456"), "1234…")
        XCTAssertEqual(displayTitle("网易云音乐播放器"), "网易云音…")
    }
    func testWhitespaceTrimmed() {
        XCTAssertEqual(displayTitle("  微信  "), "微信")
    }
    func testEmptyStaysEmpty() {
        XCTAssertEqual(displayTitle(""), "")
    }
    func testEmojiCountsAsOneCharacter() {
        XCTAssertEqual(displayTitle("👍👍👍👍👍"), "👍👍👍👍👍")
        XCTAssertEqual(displayTitle("👍👍👍👍👍👍"), "👍👍👍👍…")
    }
    func testBoundaryMaxCharacters() {
        XCTAssertEqual(displayTitle("ABC", maxCharacters: 1), "…")
        XCTAssertEqual(displayTitle("A", maxCharacters: 1), "A")
        XCTAssertEqual(displayTitle("ABC", maxCharacters: 0), "")
    }
}
