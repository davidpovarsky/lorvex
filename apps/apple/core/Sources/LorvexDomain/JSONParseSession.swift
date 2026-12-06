import Foundation
import Synchronization

/// A bounded memo of the original pure JSON parser during one synchronous
/// hydration. It retains at most one input of 64 KiB and its value; the parsed
/// value's allocation overhead is additional to that input-byte bound.
public final class JSONParseSession: Sendable {
  @TaskLocal private static var current: JSONParseSession?

  private struct Entry: Sendable {
    let bytes: Data
    // An entry containing nil is a cached syntax rejection, not JSON null.
    let value: JSONValue?
  }

  private struct State: Sendable {
    var entry: Entry?
    var finished = false
  }

  private let state = Mutex(State())
  private static let maximumInputBytes = 64 * 1024

  public init() {}

  /// The caller installs this on the queue that performs the synchronous work.
  /// Nested scopes restore their predecessor on both return and throw.
  public func withScope<Result>(_ operation: () throws -> Result) rethrows -> Result {
    try Self.$current.withValue(self, operation: operation)
  }

  /// Release retained data and make any escaped scope permanently uncached.
  public func finish() {
    state.withLock {
      $0.entry = nil
      $0.finished = true
    }
  }

  /// Parse through the original parser, reusing a value within this hydration scope.
  public static func parse(_ raw: String) -> JSONValue? {
    guard let current else { return JSONValue.parse(raw) }
    return current.value(for: raw) { JSONValue.parse(raw) }
  }

  private func value(for raw: String, compute: () -> JSONValue?) -> JSONValue? {
    guard raw.utf8.count <= Self.maximumInputBytes else { return compute() }
    // String equality folds Unicode canonical equivalence; parser output must
    // retain the actual authored UTF-8 bytes instead.
    let bytes = Data(raw.utf8)
    let cached: Entry? = state.withLock {
      guard !$0.finished, let entry = $0.entry, entry.bytes == bytes else { return nil }
      return entry
    }
    if let cached { return cached.value }

    // Never hold the mutex while running the original parser.
    let value = compute()
    state.withLock {
      if !$0.finished { $0.entry = Entry(bytes: bytes, value: value) }
    }
    return value
  }
}
