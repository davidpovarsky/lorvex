import Foundation

/// A queued editor save belongs to one presentation of one live workspace.
/// This is an admission fence before the original Store operation, not a
/// second task engine or a rollback of a write already dispatched to the Store.
@MainActor
final class MobileTaskWorkspaceEditorAdmission {
  let id = UUID()
  let scope: MobileTaskWorkspaceReadScope
  private let isActiveScope: @MainActor () -> Bool
  private var revoked = false
  private var operationInFlight = false

  init(
    scope: MobileTaskWorkspaceReadScope,
    replacing previous: MobileTaskWorkspaceEditorAdmission? = nil,
    isActiveScope: @escaping @MainActor () -> Bool
  ) {
    previous?.invalidate()
    self.scope = scope
    self.isActiveScope = isActiveScope
  }

  func isCurrent(in store: MobileStore) -> Bool {
    !revoked && scope.isCurrent(in: store) && isActiveScope()
  }

  func invalidate() {
    revoked = true
  }

  func perform<Value>(
    in store: MobileStore,
    _ operation: @MainActor () async throws -> Value
  ) async throws -> Value {
    try Task.checkCancellation()
    guard isCurrent(in: store), !operationInFlight else { throw CancellationError() }
    operationInFlight = true
    defer { operationInFlight = false }
    return try await operation()
  }
}
