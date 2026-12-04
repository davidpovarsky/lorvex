import Foundation
import Synchronization

/// A bounded memo of the original pure JSON parser during one synchronous
/// hydration. It retains at most one input of 64 KiB and its value; the parsed
/// value's allocation overhead is additional to that input-byte bound.
public final class JSONParseSession: Sendable {
  @TaskLocal private static var scopedSession: JSONParseSession?
  // A process-wide hint contains no inputs or results. Zero takes the original
  // uncached path; a positive count still requires this caller's task-local
  // session. A stale hint can only miss a memo opportunity.
  private static let activeScopes = Atomic<UInt>(0)

  static var current: JSONParseSession? {
    guard activeScopes.load(ordering: .relaxed) != 0 else { return nil }
    return scopedSession
  }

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
    Self.activeScopes.wrappingAdd(1, ordering: .relaxed)
    defer { Self.activeScopes.wrappingSubtract(1, ordering: .relaxed) }
    return try Self.$scopedSession.withValue(self, operation: operation)
  }

  /// Release retained data and make any escaped scope permanently uncached.
  public func finish() {
    state.withLock {
      $0.entry = nil
      $0.finished = true
    }
  }

  func value(for raw: String, compute: () -> JSONValue?) -> JSONValue? {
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
