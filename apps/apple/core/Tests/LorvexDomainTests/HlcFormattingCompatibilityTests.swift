import Foundation
import XCTest

@testable import LorvexDomain

/// The independent oracle is the exact formatter used before this optimization.
/// Equality is checked as UTF-8 bytes because persisted HLCs use BINARY ordering.
final class HlcFormattingCompatibilityTests: XCTestCase {
  private func originalDescription(_ value: Hlc) -> String {
    let phys = String(format: "%0\(HlcConstants.physicalMsDigits)llu", value.physicalMs)
    let ctr = String(format: "%0\(HlcConstants.counterDigits)u", value.counter)
    return "\(phys)_\(ctr)_\(value.deviceSuffix)"
  }

  private func assertOriginalBytes(
    _ value: Hlc, file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertEqual(
      Array(value.description.utf8), Array(originalDescription(value).utf8),
      "physical=\(value.physicalMs), counter=\(value.counter)", file: file, line: line)
  }

  func testEveryCounterMatchesOriginalAtPhysicalBoundaries() throws {
    let physicalValues: [UInt64] = [
      0, 1_711_060_000_000, Hlc.maxOperationalWirePhysicalMs, Hlc.maxPhysicalMs,
    ]
    for physical in physicalValues {
      for counter in UInt32(0)...Hlc.maxCounter {
        assertOriginalBytes(
          try Hlc(
            physicalMs: physical, counter: counter,
            deviceSuffix: "abcdef0123456789"))
      }
    }
  }

  func testDecimalWidthTransitionsAndNormalizedSuffixesMatchOriginal() throws {
    var physicalValues: Set<UInt64> = [
      0, Hlc.maxOperationalWirePhysicalMs - 1, Hlc.maxOperationalWirePhysicalMs,
      Hlc.maxOperationalWirePhysicalMs + 1, Hlc.maxPhysicalMs - 1, Hlc.maxPhysicalMs,
    ]
    var power: UInt64 = 1
    while power <= Hlc.maxPhysicalMs {
      physicalValues.insert(power - 1)
      physicalValues.insert(power)
      if power < Hlc.maxPhysicalMs { physicalValues.insert(power + 1) }
      if power > Hlc.maxPhysicalMs / 10 { break }
      power *= 10
    }
    let counters: [UInt32] = [0, 1, 9, 10, 99, 100, 999, 1000, 9998, 9999]
    let suffixes = ["0000000000000000", "ABCDEF0123456789", "ffffffffffffffff"]
    for physical in physicalValues.sorted() {
      for counter in counters {
        for suffix in suffixes {
          assertOriginalBytes(
            try Hlc(physicalMs: physical, counter: counter, deviceSuffix: suffix))
        }
      }
    }
  }

  func testUncheckedOverWidthUnsignedValuesKeepOriginalMinimumWidthAndSuffixBytes() {
    // The public constructors still reject these over-range values. The formatter
    // retains the old minimum-width behavior even for this internal-only seam.
    let physicalValues: [UInt64] = [0, Hlc.maxPhysicalMs, Hlc.maxPhysicalMs + 1, UInt64.max]
    let counters: [UInt32] = [0, Hlc.maxCounter, Hlc.maxCounter + 1, UInt32.max]
    let suffixes = ["ABCDEF0123456789", "א\u{05B7}😀e\u{0301}"]
    for physical in physicalValues {
      for counter in counters {
        for suffix in suffixes {
          assertOriginalBytes(
            Hlc(uncheckedPhysicalMs: physical, counter: counter, deviceSuffix: suffix))
        }
      }
    }
  }

  func testDeterministicValuesPreserveCanonicalParseAndCodableBytes() throws {
    var state: UInt64 = 0x4c4f52564558484c
    func next() -> UInt64 {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return state
    }
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    let suffixes = [
      "0000000000000000", "ABCDEF0123456789", "ffffffffffffffff", "0123456789abcdef",
    ]
    for index in 0..<2048 {
      let value = try Hlc(
        physicalMs: next() % (Hlc.maxPhysicalMs + 1),
        counter: UInt32(next() % UInt64(Hlc.maxCounter + 1)),
        deviceSuffix: suffixes[index % suffixes.count])
      let original = originalDescription(value)
      assertOriginalBytes(value)
      XCTAssertEqual(try Hlc.parseCanonical(original), value)
      let data = try encoder.encode(value)
      XCTAssertEqual(data, try encoder.encode(original))
      XCTAssertEqual(try decoder.decode(Hlc.self, from: data), value)
    }
  }

  func testCanonicalRejectionsKeepOriginalErrorPrecedence() {
    let malformedSuffix = "abcdef012345678!"
    let cases: [(String, HlcParseError)] = [
      ("not-an-hlc", .invalidFormat("not-an-hlc")),
      ("+1_+2_bad", .invalidPhysicalMs("+1")),
      (
        "10000000000000_no_bad",
        .physicalMsOutOfRange(Hlc.maxPhysicalMs + 1)
      ),
      ("1_+2_bad", .invalidCounter("+2")),
      ("1_10000_bad", .counterOutOfRange(Hlc.maxCounter + 1)),
      ("1_2_", .emptyDeviceSuffix),
      ("1_2_bad", .invalidDeviceSuffixLength(suffix: "bad", expected: 16, actual: 3)),
      (
        "0000000000001_0002_\(malformedSuffix)",
        .invalidDeviceSuffixCharset(malformedSuffix)
      ),
      ("1_2_ABCDEF0123456789", .invalidFormat("1_2_ABCDEF0123456789")),
    ]
    for (wire, expected) in cases {
      XCTAssertThrowsError(try Hlc.parseCanonical(wire), wire) { error in
        XCTAssertEqual(error as? HlcParseError, expected, wire)
      }
    }
  }
}
