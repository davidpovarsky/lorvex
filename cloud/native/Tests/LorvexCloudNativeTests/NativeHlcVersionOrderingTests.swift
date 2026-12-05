import Foundation
import XCTest
import LorvexDomain

/// The oracle below is frozen from the pre-optimization Hlc.swift comparison
/// implementation. It preserves the numeric canonical shortcut and byte fallback.
final class NativeHlcVersionOrderingTests: XCTestCase {
  private func expectOriginal(_ left: String, _ right: String,
                              file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(compareVersionsWithFallback(left, right),
                   frozenVersionCompare(left, right),
                   "UTF-8 \(Array(left.utf8)) versus \(Array(right.utf8))",
                   file: file, line: line)
  }

  func testCanonicalBoundaryMatrixMatchesFrozenOriginalComparator() throws {
    let physical: [UInt64] = [0, 1, 9, 10, 999_999_999_999, 1_000_000_000_000,
                              Hlc.maxOperationalWirePhysicalMs, Hlc.maxPhysicalMs]
    let counters: [UInt32] = [0, 1, 9, 10, 99, 100, 9_998, 9_999]
    let suffixes = ["0000000000000000", "0000000000000001", "ffffffffffffffff"]
    var values: [String] = []
    for time in physical {
      for counter in counters {
        for suffix in suffixes {
          values.append(try Hlc(physicalMs: time, counter: counter, deviceSuffix: suffix).description)
        }
      }
    }
    XCTAssertEqual(values.count, 192)
    for left in values {
      for right in values { expectOriginal(left, right) }
    }
  }

  func testEveryCounterAndCarryKeepsOriginalOrdering() throws {
    let suffix = "0123456789abcdef"
    for counter in UInt32(0)...Hlc.maxCounter {
      let value = try Hlc(physicalMs: 1_234_567_890_123, counter: counter, deviceSuffix: suffix).description
      let next = try Hlc(physicalMs: counter == Hlc.maxCounter ? 1_234_567_890_124 : 1_234_567_890_123,
                         counter: counter == Hlc.maxCounter ? 0 : counter + 1,
                         deviceSuffix: suffix).description
      expectOriginal(value, value)
      expectOriginal(value, next)
      expectOriginal(next, value)
      XCTAssertEqual(compareVersionsWithFallback(value, next), .orderedAscending)
      XCTAssertEqual(compareVersionsWithFallback(next, value), .orderedDescending)
    }
  }

  func testMalformedUnicodeAndEveryASCIIPositionMatchOriginalFallback() {
    let canonical = "1234567890123_4567_0123456789abcdef"
    let bytes = Array(canonical.utf8)
    let values = [
      "", "_", "__", "0_0_0123456789abcdef", "+1234567890123_4567_0123456789abcdef",
      "-1234567890123_4567_0123456789abcdef", "12345678901234_4567_0123456789abcdef",
      "1234567890123_10000_0123456789abcdef", "1234567890123_4567_0123456789ABCDEF",
      "1234567890123_4567_0123456789abcdeg", "1234567890123_4567_0123456789abcdef_",
      "\0", "\u{FEFF}", "é", "e\u{301}", "שלום", "漢字", "🗓️",
      "１２３４５６７８９０１２３_4567_0123456789abcdef",
      "1234567890123_٤٥٦٧_0123456789abcdef", "zzz", canonical,
      String(repeating: "0", count: 70_000) + "_0_0123456789abcdef",
      "1234567890123_4567_" + String(repeating: "f", count: 70_000)
    ]
    for left in values {
      for right in values { expectOriginal(left, right) }
    }
    for index in bytes.indices {
      for replacement in UInt8(0)...UInt8(127) {
        var mutated = bytes
        mutated[index] = replacement
        let value = String(bytes: mutated, encoding: .utf8)! // Every byte is known ASCII.
        expectOriginal(value, canonical)
        expectOriginal(canonical, value)
      }
    }
    XCTAssertEqual(compareVersionsWithFallback("é", "e\u{301}"), .orderedDescending)
    XCTAssertEqual(compareVersionsWithFallback("e\u{301}", "é"), .orderedAscending)
  }

  func testCanonicalPreferenceRemainsDistinctFromRawVersionOrdering() {
    let canonical = "1234567890123_4567_0123456789abcdef"
    let tainted = "zzzz"
    XCTAssertEqual(compareVersionsWithFallback(canonical, tainted), .orderedAscending)
    XCTAssertTrue(canonicalPreferringDominates(incoming: canonical, existing: tainted))
    XCTAssertFalse(canonicalPreferringDominates(incoming: tainted, existing: canonical))
    XCTAssertFalse(canonicalPreferringDominates(incoming: canonical, existing: canonical))
    XCTAssertEqual(compareVersionsWithFallback("A", "a"), .orderedAscending)
    XCTAssertTrue(canonicalPreferringDominates(incoming: "a", existing: "A"))
    XCTAssertFalse(canonicalPreferringDominates(incoming: "A", existing: "a"))
  }
}

private func frozenVersionCompare(_ left: String, _ right: String)
  -> ComparisonResult
{
  if let ordering = frozenCanonicalCompare(left, right) { return ordering }
  // Byte compare fallback.
  if left.utf8.lexicographicallyPrecedes(right.utf8) { return .orderedAscending }
  if right.utf8.lexicographicallyPrecedes(left.utf8) { return .orderedDescending }
  return .orderedSame
}

private func frozenCanonicalCompare(_ left: String, _ right: String)
  -> ComparisonResult?
{
  guard let l = frozenCanonicalSegments(left),
        let r = frozenCanonicalSegments(right) else { return nil }
  if l.phys != r.phys { return l.phys < r.phys ? .orderedAscending : .orderedDescending }
  if l.ctr != r.ctr { return l.ctr < r.ctr ? .orderedAscending : .orderedDescending }
  // The suffix is guaranteed 16 lowercase-hex bytes by the split, so a plain
  // byte compare matches SQLite BINARY exactly — no case folding.
  if l.suffix.utf8.lexicographicallyPrecedes(r.suffix.utf8) { return .orderedAscending }
  if r.suffix.utf8.lexicographicallyPrecedes(l.suffix.utf8) { return .orderedDescending }
  return .orderedSame
}

/// Split a string into canonical HLC segments, or `nil` if it is not exactly
/// canonical. Returning `nil` routes the caller to the byte-compare fallback,
/// which is the ground truth for ordering; the numeric fast path here must only
/// fire for strings whose three fixed-width segments byte-sort identically to
/// numeric order. Each segment is held to its exact width AND charset — the two
/// numeric segments all ASCII digits, the suffix 16 lowercase-hex bytes — so a
/// sign-prefixed digit, an over-range width, a non-hex suffix, or mixed case
/// (any string that byte-sorts differently from its numeric interpretation) is
/// rejected rather than parsed.
private func frozenCanonicalSegments(_ s: String)
  -> (phys: UInt64, ctr: UInt32, suffix: String)?
{
  let parts = s.split(separator: "_", omittingEmptySubsequences: false)
  guard parts.count == 3,
        parts[0].count == HlcConstants.physicalMsDigits,
        parts[1].count == HlcConstants.counterDigits,
        parts[2].count == HlcConstants.deviceSuffixHexLen,
        parts[0].utf8.allSatisfy(frozenIsAsciiDigit),
        parts[1].utf8.allSatisfy(frozenIsAsciiDigit),
        parts[2].utf8.allSatisfy(frozenIsLowercaseHex),
        let phys = UInt64(parts[0]),
        let ctr = UInt32(parts[1])
  else { return nil }
  return (phys, ctr, String(parts[2]))
}

/// ASCII digit `0`…`9`. Canonical HLC numeric segments admit no sign or other
/// byte, so numeric order stays identical to raw-byte order.
private func frozenIsAsciiDigit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }

/// Lowercase-hex byte `0`…`9` / `a`…`f`. The canonical device suffix charset;
/// uppercase is excluded so the suffix byte-sorts identically to its stored form.
private func frozenIsLowercaseHex(_ b: UInt8) -> Bool {
  (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x66)
}
