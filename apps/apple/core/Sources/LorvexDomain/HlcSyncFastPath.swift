import Foundation

extension Hlc {
  /// Format the same clock bytes for live sync without Foundation format strings.
  package var syncVersionString: String {
    let physical = String(physicalMs)
    let logical = String(counter)
    let physicalPadding = String(
      repeating: "0", count: max(0, HlcConstants.physicalMsDigits - physical.utf8.count))
    let logicalPadding = String(
      repeating: "0", count: max(0, HlcConstants.counterDigits - logical.utf8.count))
    return "\(physicalPadding)\(physical)_\(logicalPadding)\(logical)_\(deviceSuffix)"
  }

  /// Decode canonical sync stamps without changing the frozen backup v1 parser.
  package static func parseSyncVersion(_ raw: String) throws -> Hlc {
    if let stamp = parseSyncASCII(raw) { return stamp }
    return try parseCanonical(raw)
  }

  /// Recognize only the exact fixed-width lowercase ASCII wire form. Every
  /// other input still follows the original parser, including its typed errors
  /// and normalization order. Fixed widths bound both integer accumulators.
  private static func parseSyncASCII(_ s: String) -> Hlc? {
    s.utf8.withContiguousStorageIfAvailable { bytes -> Hlc? in
      guard bytes.count == 35, bytes[13] == 0x5f, bytes[18] == 0x5f else { return nil }
      var physicalMs: UInt64 = 0
      for index in 0..<13 {
        let byte = bytes[index]
        guard (0x30...0x39).contains(byte) else { return nil }
        physicalMs = physicalMs * 10 + UInt64(byte - 0x30)
      }
      var counter: UInt32 = 0
      for index in 14..<18 {
        let byte = bytes[index]
        guard (0x30...0x39).contains(byte) else { return nil }
        counter = counter * 10 + UInt32(byte - 0x30)
      }
      for index in 19..<35 {
        guard (0x30...0x39).contains(bytes[index]) || (0x61...0x66).contains(bytes[index]) else { return nil }
      }
      guard let suffix = String(bytes: bytes[19..<35], encoding: .utf8) else { return nil }
      return Hlc(uncheckedPhysicalMs: physicalMs, counter: counter, deviceSuffix: suffix)
    } ?? nil
  }
}

/// Fixed-width canonical versions sort by their original UTF-8 bytes, as do
/// noncanonical versions under the legacy comparison fallback.
package func compareSyncVersionBytes(_ left: String, _ right: String) -> ComparisonResult {
  if left.utf8.lexicographicallyPrecedes(right.utf8) { return .orderedAscending }
  if right.utf8.lexicographicallyPrecedes(left.utf8) { return .orderedDescending }
  return .orderedSame
}
