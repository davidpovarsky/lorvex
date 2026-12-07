import Foundation
import LorvexDomain
import XCTest

/// Compatibility controls for the canonical ASCII fast path. The slow oracle
/// below preserves the original 42b470 parser and error precedence; it exists
/// only in this test target and does not participate in product execution.
final class NativeHlcParsingCompatibilityTests: XCTestCase {
  private enum Outcome: Equatable {
    case value(Hlc, Data)
    case failure(HlcParseError, Data)
    case unexpected(String)
  }

  private func outcome(_ body: () throws -> Hlc) -> Outcome {
    do {
      let value = try body()
      return .value(value, Data(value.description.utf8))
    } catch let error as HlcParseError {
      return .failure(error, Data(String(describing: error).utf8))
    } catch { return .unexpected(String(reflecting: error)) }
  }

  private func assertCompatible(_ input: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(outcome { try Hlc.parse(input) },
      outcome { try originalParse(input) }, input, file: file, line: line)
    XCTAssertEqual(outcome { try Hlc.parseCanonical(input) }, outcome {
      let value = try originalParse(input)
      guard value.description == input else { throw HlcParseError.invalidFormat(input) }
      return value
    }, input, file: file, line: line)
    // Exercise the package fast path directly without changing its original fallback.
    XCTAssertEqual(outcome { try Hlc.parseSyncVersion(input) },
      outcome { try Hlc.parseCanonical(input) }, input, file: file, line: line)
  }

  func testPriorHlcVectorsAndUnicodeFallbackKeepExactResultsAndErrors() {
    // Canonical, sign, case, padding, overflow and ordering vectors from the
    // prior HlcTests/HlcFormattingCompatibilityTests qualification, extended
    // with Unicode and malformed segment boundaries.
    let vectors = [
      "0000000000000_0000_0000000000000000",
      "0000000000000_0000_abcdef0123456789",
      "0000000000000_0001_0000000000000000",
      "0001711060000_0042_abcdef0123456789",
      "0001711060000_0042_abcdef012345678a",
      "0001711060000_0043_0000000000000000",
      "0009999999999_9999_ffffffffffffffff",
      "9999999999999_9999_ffffffffffffffff",
      "1711060000_42_abcdef0123456789",
      "0001711060000_0042_ABCDEF0123456789",
      "1_2_ABCDEF0123456789",
      "0_0_0000000000000000",
      "00000000000000_00000_ffffffffffffffff",
      "+001711060000_0042_abcdef0123456789",
      "0001711060000_+042_abcdef0123456789",
      "0001711060000_-042_abcdef0123456789",
      "0001711060000_-0_abcdef0123456789",
      "not-an-hlc",
      "0001711060000__abcdef0123456789",
      "0001711060000_0042_",
      "0001711060000_0042_zzzzzzzzzzzzzzzz",
      "0001711060000_0042_abcdef012345678!",
      "99999999999999_0000_abcdef0123456789",
      "0001711060000_10000_abcdef0123456789",
      "0001711060000_0042_abcdef012345678",
      "garbage-a",
      "garbage-b",
      "+1_+2_bad",
      "10000000000000_no_bad",
      "1_+2_bad",
      "1_10000_bad",
      "1_2_",
      "1_2_bad",
      "0000000000001_0002_abcdef012345678!",
      "18446744073709551616_0000_0123456789abcdef",
      "1_4294967296_0123456789abcdef",
      "_0000_0123456789abcdef",
      "0001711060000_0042_abcdef0123456789_extra",
      "0001711060000 0042 abcdef0123456789",
      " 0001711060000_0042_abcdef0123456789",
      "0001711060000_0042_abcdef0123456789\n",
      "٠٠٠١٧١١٠٦٠٠٠٠_0042_abcdef0123456789",
      "0001711060000_００４２_abcdef0123456789",
      "0001711060000_0042_ébcdef0123456789",
      "0001711060000_0042_ébcdef0123456789",
      "0001711060000_0042_Kbcdef0123456789",
      "0001711060000_0042_İbcdef0123456789",
      "0001711060000_0042_😀bcdef0123456789",
      "0001711060000_0042_﻿bcdef0123456789",
      "",
    ]
    XCTAssertEqual(vectors.count, 50)
    for input in vectors { assertCompatible(input) }
  }

  func testEveryCounterAtPhysicalBoundariesMatchesOriginalFallback() throws {
    for physical in [UInt64(0), 1_711_060_000_000,
      Hlc.maxOperationalWirePhysicalMs, Hlc.maxPhysicalMs] {
      for counter in UInt32(0)...Hlc.maxCounter {
        let value = try Hlc(physicalMs: physical, counter: counter, deviceSuffix: "abcdef0123456789")
        assertCompatible(value.description)
        // An extra leading zero forces the unchanged noncanonical parser.
        XCTAssertEqual(try Hlc.parse(value.description), try Hlc.parse("0" + value.description))
      }
    }
  }

  func testEveryASCIIByteAtEveryCanonicalPositionKeepsFallbackRefusalOrder() {
    let original = Array("0001711060000_0042_abcdef0123456789".utf8)
    for index in original.indices {
      for replacement in UInt8(0)...127 {
        var bytes = original
        bytes[index] = replacement
        assertCompatible(String(bytes: bytes, encoding: .utf8)!)
      }
    }
    for index in original.indices {
      let left = String(bytes: original[..<index], encoding: .utf8)!
      let right = String(bytes: original[(index + 1)...], encoding: .utf8)!
      for scalar in ["é", "e\u{301}", "😀", "\u{feff}", "١"] {
        assertCompatible(left + scalar + right)
      }
    }
  }

  func testDeterministicCanonicalValuesPreserveCodableAndExactBytes() throws {
    var state: UInt64 = 0x4c4f52564558484c
    let encoder = JSONEncoder(), decoder = JSONDecoder()
    for _ in 0..<2048 {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      let physical = state % (Hlc.maxPhysicalMs + 1)
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      let counter = UInt32(state % UInt64(Hlc.maxCounter + 1))
      let suffix = String(state, radix: 16)
      let value = try Hlc(physicalMs: physical, counter: counter,
        deviceSuffix: String(repeating: "0", count: 16 - suffix.count) + suffix)
      let wire = value.description
      assertCompatible(wire)
      XCTAssertEqual(try decoder.decode(Hlc.self, from: encoder.encode(wire)), value)
      XCTAssertEqual(try encoder.encode(Hlc.parseCanonical(wire)), try encoder.encode(wire))
    }
  }

  private func originalParse(_ s: String) throws -> Hlc {
    let parts = s.split(separator: "_", maxSplits: 2, omittingEmptySubsequences: false)
    guard parts.count == 3 else {
      throw HlcParseError.invalidFormat(s)
    }
    let physStr = String(parts[0])
    let ctrStr = String(parts[1])
    let suffix = String(parts[2])

    guard physStr.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }), let physicalMs = UInt64(physStr) else {
      throw HlcParseError.invalidPhysicalMs(physStr)
    }
    if physicalMs > Hlc.maxPhysicalMs {
      throw HlcParseError.physicalMsOutOfRange(physicalMs)
    }
    guard ctrStr.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }), let counter = UInt32(ctrStr) else {
      throw HlcParseError.invalidCounter(ctrStr)
    }
    if counter > Hlc.maxCounter {
      throw HlcParseError.counterOutOfRange(counter)
    }
    let lower = suffix.contains(where: { $0.isUppercase }) ? suffix.lowercased() : suffix
    try originalValidateDeviceSuffix(lower)
    return try Hlc(physicalMs: physicalMs, counter: counter, deviceSuffix: lower)
  }


  private func originalValidateDeviceSuffix(_ suffix: String) throws {
    if suffix.isEmpty { throw HlcParseError.emptyDeviceSuffix }
    if suffix.count != HlcConstants.deviceSuffixHexLen {
      throw HlcParseError.invalidDeviceSuffixLength(
        suffix: suffix,
        expected: HlcConstants.deviceSuffixHexLen,
        actual: suffix.count)
    }
    for scalar in suffix.unicodeScalars {
      let v = scalar.value
      let isHex = (0x30...0x39).contains(v) || (0x61...0x66).contains(v) || (0x41...0x46).contains(v)
      if !isHex { throw HlcParseError.invalidDeviceSuffixCharset(suffix) }
    }
  }
}
