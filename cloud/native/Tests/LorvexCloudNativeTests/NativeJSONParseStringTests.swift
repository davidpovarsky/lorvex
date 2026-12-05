import Foundation
import LorvexCloudNativeCore
import LorvexDomain
import XCTest

final class NativeJSONParseStringTests: XCTestCase {
  private func assertString(_ input: String, bytes: Data, file: StaticString = #filePath, line: UInt = #line) {
    guard case .string(let result)? = JSONValue.parse(input) else {
      return XCTFail("Valid string rejected", file: file, line: line)
    }
    XCTAssertEqual(Data(result.utf8), bytes, file: file, line: line)
  }

  func testUnescapedStringsKeepExactUnicodeBytes() {
    let examples = ["", "ascii keys and values", "café", "cafe\u{0301}",
      "שָׁלוֹם", "العربية", "中文", "👩‍👩‍👦", "\u{007f}", "\u{0080}", "\u{10ffff}"]
    for value in examples {
      assertString("\"\(value)\"", bytes: Data(value.utf8))
    }
    // Deterministic independent valid-scalar corpus spans each UTF-8 width,
    // noncharacters, combining marks and both sides of the surrogate gap.
    var values: [UInt32] = [0x20, 0x7f, 0x80, 0x7ff, 0x800, 0xd7ff, 0xe000,
      0xffff, 0x10000, 0x10ffff, 0x2028, 0x2029, 0xfeff]
    values.append(contentsOf: stride(from: UInt32(0x20), through: 0x10ffff, by: 997))
    for raw in values {
      guard let scalar = Unicode.Scalar(raw) else { continue }
      let value = String(scalar)
      let encoded = try! JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
      // Foundation's existing run decoder consumes an initial UTF-8 BOM.
      // Preserve this established behavior separately from escape decoding.
      let expected = raw == 0xfeff ? Data() : Data(value.utf8)
      assertString(String(data: encoded, encoding: .utf8)!, bytes: expected)
    }
  }

  func testByteOrderMarkRetainsExistingRunBoundaryBehavior() {
    let bom = "\u{feff}"
    assertString("\"\(bom)tail\"", bytes: Data("tail".utf8))
    assertString("\"prefix\(bom)tail\"", bytes: Data("prefix\(bom)tail".utf8))
    assertString("\"\\n\(bom)tail\"", bytes: Data("\ntail".utf8))
    assertString(#""\uFEFFtail""#, bytes: Data("\(bom)tail".utf8))
    assertString("\"\(bom)\\n\(bom)tail\"", bytes: Data("\ntail".utf8))
  }

  func testEscapesBeforeBetweenAndAfterUnicodeRunsKeepExactBytes() {
    let cases: [(String, String)] = [
      (#""a\"b\\c\/d\b\f\n\r\t""#, "a\"b\\c/d\u{8}\u{c}\n\r\t"),
      (#""\u0061plain""#, "aplain"),
      (#""plain\u0061""#, "plaina"),
      (#""cafe\u0301""#, "cafe\u{0301}"),
      (#""\uD83D\uDE00שלום\u0000tail""#, "😀שלום\u{0}tail"),
      (#""שלום\nالعربية\t中文""#, "שלום\nالعربية\t中文"),
      (#""\u007f\u0080\u07ff\u0800\uD7ff\uE000\uFFFF""#, "\u{7f}\u{80}\u{7ff}\u{800}\u{d7ff}\u{e000}\u{ffff}")
    ]
    for (raw, value) in cases { assertString(raw, bytes: Data(value.utf8)) }
  }

  func testControlCharactersAndInvalidEscapeBoundariesAreRejected() {
    for byte in UInt8(0)..<32 {
      let control = String(Unicode.Scalar(byte))
      for prefix in ["", "plain", "עברית", #"escaped\n"#] {
        XCTAssertNil(JSONValue.parse("\"\(prefix)\(control)tail\""))
      }
    }
    for raw in [#""\"#, #""prefix\"#, #""\u""#, #""\u0""#, #""\u000""#,
      #""\uZZZZ""#, #""\ud800""#, #""\udc00""#, #""\ud800\u0041""#,
      #""\ud800x""#, #""\x20""#, #""good"bad"#, "\"unterminated",
      "\"עברית", #""\uD83D\uDE0""#] {
      XCTAssertNil(JSONValue.parse(raw), raw)
    }
  }

  func testMalformedUTF8CannotCrossTheNativeRequestBoundary() throws {
    // The public domain parser accepts String, which always contains valid
    // UTF-8. The original native wire decoder must reject malformed byte input
    // before it can reach that String-based API; no lossy replacement is allowed.
    let prefix = Data(#"{"envelopes":[],"arguments":{"id":"test"},"device_id":"test","action":""#.utf8)
    let suffix = Data(#""}"#.utf8)
    let invalid: [[UInt8]] = [
      [0x80], [0xbf], [0xc0, 0xaf], [0xc1, 0xbf], [0xc2],
      [0xe0, 0x80, 0x80], [0xed, 0xa0, 0x80], [0xe2, 0x82],
      [0xf0, 0x80, 0x80, 0x80], [0xf4, 0x90, 0x80, 0x80],
      [0xf0, 0x9f, 0x98], [0xf5, 0x80, 0x80, 0x80], [0xff]
    ]
    for bytes in invalid {
      XCTAssertNil(String(bytes: bytes, encoding: .utf8))
      XCTAssertThrowsError(try JSONDecoder().decode(NativeRequest.self,
        from: prefix + Data(bytes) + suffix))
    }
    for value in ["plain", "עברית", "é", "😀"] {
      let request = try JSONDecoder().decode(NativeRequest.self,
        from: prefix + Data(value.utf8) + suffix)
      XCTAssertEqual(Data(request.action.utf8), Data(value.utf8))
    }
  }

  func testStringBoundariesDoNotConsumeContainerSyntax() throws {
    let input = #"{"empty":"","quotes":"\"","nested":["x",{"k":"y"}],"dup":"first","dup":"last"}"#
    let expected: JSONValue = .object([
      "empty": .string(""), "quotes": .string("\""),
      "nested": .array([.string("x"), .object(["k": .string("y")])]),
      "dup": .string("last")
    ])
    XCTAssertEqual(JSONValue.parse(input), expected)
    for raw in [#"["x" "y"]"#, #"{"x" "y"}"#, #"["x",]"#, #"{"x":"y",}"#,
      #""x"[]"#, #""x"null"#] { XCTAssertNil(JSONValue.parse(raw), raw) }
    let near = String(repeating: "[", count: 31) + #""value""# + String(repeating: "]", count: 31)
    let over = "[" + near + "]"
    XCTAssertNotNil(JSONValue.parse(near))
    XCTAssertNil(JSONValue.parse(over))
  }

  func testLongRunsAndEscapesAtMemoBoundaryPreserveBytes() throws {
    for count in [0, 1, 15, 16, 127, 128, 65_532, 65_534, 65_535, 131_072] {
      let value = String(repeating: "a", count: count) + "ש😀"
      for text in [value, value + "\n", "\t" + value, value + "\u{0}tail"] {
        let raw = try JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed])
        assertString(String(data: raw, encoding: .utf8)!, bytes: Data(text.utf8))
      }
    }
  }

  func testDeterministicMixedStringsRoundTripThroughIndependentEncoder() throws {
    let atoms = ["a", "é", "e\u{301}", "ש", "中", "😀", "\\", "\"", "/", "\n", "\u{0}", "\u{7f}"]
    var state: UInt64 = 0x51f250
    for _ in 0..<512 {
      var value = ""
      for _ in 0..<24 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        value += atoms[Int((state >> 32) % UInt64(atoms.count))]
      }
      let raw = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
      assertString(String(data: raw, encoding: .utf8)!, bytes: Data(value.utf8))
    }
  }
}
