import Foundation
import XCTest
@testable import LorvexDomain

final class RichContentDocumentTests: XCTestCase {
  private func document(_ source: String) throws -> String {
    try canonicalizeJSON(
      .object([
        "schemaVersion": .int(1), "source": .string(source),
        "plainText": .string("שלום"), "snapshot": .object(["values": .object(["done": .bool(true)])]),
      ]))
  }

  func testPreservesUnicodeQuotesAndInteractiveStateWithoutSanitizing() throws {
    let source = "שלום \"quoted\" \u{202E} source\nnext"
    let raw = try document(source)
    let canonical = try RichContentDocument.canonicalJSON(raw)
    XCTAssertEqual(JSONValue.parse(canonical), JSONValue.parse(raw))
    XCTAssertEqual(RichContentDocument.plainText(canonical), "שלום")
    XCTAssertThrowsError(
      try RichContentDocument.canonicalJSON(
        #"{"schemaVersion":2,"source":"future","plainText":"","snapshot":{}}"#))
  }

  func testEscapedUTF8BudgetIsInclusiveAndCountsQuotes() throws {
    let raw = try document("")
    let overhead = PayloadByteBudget.canonicalEscapedUTF8Count(raw)
    let source = String(repeating: "a", count: RichContentDocument.maximumEscapedBytes - overhead)
    let atLimit = try document(source)
    XCTAssertEqual(
      PayloadByteBudget.canonicalEscapedUTF8Count(atLimit),
      RichContentDocument.maximumEscapedBytes)
    XCTAssertNoThrow(try RichContentDocument.canonicalJSON(atLimit))
    XCTAssertThrowsError(try RichContentDocument.canonicalJSON(try document(source + "א")))
    XCTAssertThrowsError(try RichContentDocument.canonicalJSON(try document(source + "\"")))
  }

  func testCombinedBudgetDoesNotDiscardLegacyNotes() throws {
    let raw = try document("form")
    let remaining =
      RichContentDocument.maximumCombinedTaskTextBytes
      - PayloadByteBudget.canonicalEscapedUTF8Count(raw)
    XCTAssertNoThrow(
      try RichContentDocument.validateTaskBudget(
        body: String(repeating: "x", count: remaining), aiNotes: nil, richContent: raw))
    XCTAssertThrowsError(
      try RichContentDocument.validateTaskBudget(
        body: String(repeating: "x", count: remaining), aiNotes: "\n", richContent: raw))
  }
}
