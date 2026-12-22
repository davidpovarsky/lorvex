import HanlinChatUI
import HanlinPresentationKit
import Observation
import SwiftUI

/// A presentation owns the original SDK's commit barrier and the host's durable
/// writers. Task and reminder documents keep independent identities and queues.
@MainActor
@Observable
public final class LorvexRichContentSaveCoordinator {
  public let documentController = HanlinRichDocumentController()
  public private(set) var isCommitting = false
  private var pendingWriters: Set<String> = []
  @ObservationIgnored private var writers: [String: Writer] = [:]
  @ObservationIgnored private var commitTask: Task<Void, Error>?
  @ObservationIgnored private var navigationGeneration: UInt64 = 0
  @ObservationIgnored private var isPerformingNavigation = false
  private var hasUnconfirmedCommit = false

  private struct Writer {
    var attached: Bool
    let drain: @MainActor () async throws -> Void
  }

  public init() {}

  /// Receive a validated value from the host store. Intentional editor/Undo
  /// replacements continue to use the original SDK controller explicitly.
  func receiveStoredDocument(
    _ next: HanlinRichDocument, current: HanlinRichDocument?
  ) throws -> HanlinRichDocument {
    // Codable Sets may change array order across the storage boundary. Keep
    // the live value (and its SDK emission provenance) for an equivalent echo.
    if let current, current == next { return current }
    if current != nil { try documentController.replaceDocument(next) }
    return next
  }

  public var hasPendingChanges: Bool {
    isCommitting || hasUnconfirmedCommit || documentController.hasPendingChanges || !pendingWriters.isEmpty
  }

  public func registerWriter(
    _ key: String, drain: @escaping @MainActor () async throws -> Void
  ) {
    writers[key] = Writer(attached: true, drain: drain)
  }

  public func detachWriter(_ key: String) {
    writers[key]?.attached = false
    pruneDetachedWriters()
  }

  public func setWriterPending(_ key: String, _ pending: Bool) {
    if pending {
      pendingWriters.insert(key)
    } else {
      pendingWriters.remove(key)
      // A successful Retry/editor Save can finish the write that blocked an
      // earlier navigation. A still-pending SDK or sibling writer keeps the fence.
      if !isCommitting && pendingWriters.isEmpty && !documentController.hasPendingChanges {
        hasUnconfirmedCommit = false
      }
      pruneDetachedWriters()
    }
  }

  /// Use before a host Save/Done/navigation change, never from an SDK action
  /// callback. The SDK publishes all settled snapshots before the writers drain.
  public func commitPendingChanges() async throws {
    if let commitTask {
      try await commitTask.value
      return
    }
    isCommitting = true
    let operation = Task { @MainActor [self] in
      // Finalize inside the shared operation, before any joined caller resumes.
      defer {
        commitTask = nil
        isCommitting = false
        pruneDetachedWriters()
      }
      do {
        try await documentController.commitPendingChanges()
        for key in writers.keys.sorted() {
          try await writers[key]?.drain()
        }
        guard !documentController.hasPendingChanges && pendingWriters.isEmpty else {
          throw LorvexRichContentError.saveFailed
        }
        hasUnconfirmedCommit = false
      } catch {
        hasUnconfirmedCommit = true
        throw error
      }
    }
    commitTask = operation
    try await operation.value
  }

  /// Preserve the existing synchronous navigation when no rich surface is
  /// attached. With rich content, even a seemingly idle renderer must finish
  /// editing before its view is removed. Only the latest navigation request wins.
  @discardableResult
  public func performAfterSaving(
    _ action: @escaping @MainActor () -> Void,
    onFailure: @escaping @MainActor (Error) -> Void
  ) -> Task<Void, Never>? {
    // Existing compound commands may call other navigation helpers. Once the
    // outer command has drained, its complete synchronous transaction stays intact.
    if isPerformingNavigation { action(); return nil }
    navigationGeneration &+= 1
    let request = navigationGeneration
    guard !writers.isEmpty || hasPendingChanges else {
      performNavigation(action)
      return nil
    }
    return Task {
      do {
        try await commitPendingChanges()
        guard request == navigationGeneration else { return }
        performNavigation(action)
      } catch {
        guard request == navigationGeneration else { return }
        onFailure(error)
      }
    }
  }

  private func performNavigation(_ action: @MainActor () -> Void) {
    isPerformingNavigation = true
    defer { isPerformingNavigation = false }
    action()
  }

  private func pruneDetachedWriters() {
    guard !documentController.hasPendingChanges else { return }
    for key in Array(writers.keys) where !pendingWriters.contains(key) && writers[key]?.attached == false {
      writers.removeValue(forKey: key)
    }
  }
}

public extension EnvironmentValues {
  @Entry var lorvexRichContentSaveCoordinator: LorvexRichContentSaveCoordinator? = nil
}
