import XCTest

@testable import Leader_Key

final class TextInserterSegmentTests: XCTestCase {
  func testEmptyTextProducesNoSegments() {
    XCTAssertEqual(TextInserter.segments(for: ""), [])
  }

  func testCombiningMarkGraphemeStaysInOneChunk() {
    let prefix = String(repeating: "a", count: TextInserter.maxChunkUTF16Length - 1)
    let grapheme = "e\u{301}"

    XCTAssertEqual(
      TextInserter.segments(for: prefix + grapheme),
      [.text(prefix), .text(grapheme)])
  }

  func testSegmentsLimitUTF16ChunksForASCII() {
    let text = String(repeating: "a", count: 45)

    XCTAssertEqual(
      TextInserter.segments(for: text),
      [
        .text(String(repeating: "a", count: 20)),
        .text(String(repeating: "a", count: 20)),
        .text(String(repeating: "a", count: 5)),
      ])
  }

  func testCRLFMapsToNewline() {
    XCTAssertEqual(
      TextInserter.segments(for: "a\r\nb"),
      [.text("a"), .newline, .text("b")])
  }

  func testEmojiChunksCountUTF16Units() {
    let emoji = "\u{1F600}"

    let segments = TextInserter.segments(for: String(repeating: emoji, count: 25))

    XCTAssertEqual(
      segments,
      [
        .text(String(repeating: emoji, count: 10)),
        .text(String(repeating: emoji, count: 10)),
        .text(String(repeating: emoji, count: 5)),
      ])
    for segment in segments {
      if case .text(let text) = segment {
        XCTAssertLessThanOrEqual(text.utf16.count, TextInserter.maxChunkUTF16Length)
      }
    }
  }

  func testZWJEmojiSequenceStaysInOneChunk() {
    let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"

    let segments = TextInserter.segments(for: String(repeating: family, count: 4))

    XCTAssertEqual(
      segments,
      [
        .text(family),
        .text(family),
        .text(family),
        .text(family),
      ])
    for segment in segments {
      if case .text(let text) = segment {
        XCTAssertLessThanOrEqual(text.utf16.count, TextInserter.maxChunkUTF16Length)
      }
    }
  }

  func testSingleOversizeGraphemeGetsOwnChunk() {
    let grapheme = "e" + String(repeating: "\u{301}", count: 25)

    XCTAssertEqual(grapheme.count, 1)
    XCTAssertGreaterThan(grapheme.utf16.count, TextInserter.maxChunkUTF16Length)
    XCTAssertEqual(
      TextInserter.segments(for: "a" + grapheme + "b"),
      [.text("a"), .text(grapheme), .text("b")])
  }

  func testSurrogatePairStaysInOneChunk() {
    let prefix = String(repeating: "a", count: 19)
    let emoji = "😀"

    XCTAssertEqual(
      TextInserter.segments(for: prefix + emoji),
      [.text(prefix), .text(emoji)])
  }

  func testMapsNewlineAndTabAndSkipsOtherControls() {
    XCTAssertEqual(
      TextInserter.segments(for: "a\n\tb\u{0}c\rd"),
      [.text("a"), .newline, .tab, .text("bcd")])
  }

  func testChunkLengthCountsUTF16Units() {
    let grapheme = "e\u{301}"

    XCTAssertEqual(
      TextInserter.segments(for: String(repeating: grapheme, count: 45)),
      [
        .text(String(repeating: grapheme, count: 10)),
        .text(String(repeating: grapheme, count: 10)),
        .text(String(repeating: grapheme, count: 10)),
        .text(String(repeating: grapheme, count: 10)),
        .text(String(repeating: grapheme, count: 5)),
      ])
  }
}
