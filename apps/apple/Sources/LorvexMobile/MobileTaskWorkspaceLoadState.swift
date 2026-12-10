import Foundation
import Observation
import TaskVisualizationKit

/// A live read belongs to its store, account generation and requested task/list.
struct MobileTaskWorkspaceReadScope: Hashable {
  let storeID: ObjectIdentifier
  let accountID: String?
  let accountGeneration: UUID
  let rootTaskID: String?
  let listID: String?

  @MainActor
  init(store: MobileStore, accountID: String?, rootTaskID: String? = nil, listID: String? = nil) {
    storeID = ObjectIdentifier(store)
    self.accountID = accountID
    accountGeneration = store.taskWorkspacePreferences.identityRevision
    self.rootTaskID = rootTaskID
    self.listID = listID
  }

  @MainActor
  func isCurrent(in store: MobileStore) -> Bool {
    storeID == ObjectIdentifier(store)
      && store.taskWorkspacePreferences.isCurrentAccount(accountID, generation: accountGeneration)
  }
}

struct MobileTaskWorkspaceReadKey: Equatable {
  let scope: MobileTaskWorkspaceReadScope
  let revision: UInt64
}

/// Owns transient rendering state. All task reads and writes stay in MobileStore.
@MainActor
@Observable
final class MobileTaskWorkspaceLoadState {
  private var scope: MobileTaskWorkspaceReadScope?
  private var loadedSnapshot: TaskWorkspaceSnapshot?
  private var failure: String?
  @ObservationIgnored private var requestID: UUID?
  @ObservationIgnored private var pendingRead: Task<Void, Never>?

  func snapshot(for scope: MobileTaskWorkspaceReadScope) -> TaskWorkspaceSnapshot? {
    self.scope == scope ? loadedSnapshot : nil
  }

  func error(for scope: MobileTaskWorkspaceReadScope) -> String? {
    self.scope == scope ? failure : nil
  }

  func isActive(_ scope: MobileTaskWorkspaceReadScope) -> Bool {
    self.scope == scope
  }

  func select(_ scope: MobileTaskWorkspaceReadScope) {
    guard self.scope != scope else { return }
    cancel()
    self.scope = scope
    loadedSnapshot = nil
    failure = nil
  }

  func cancel() {
    requestID = nil
    pendingRead?.cancel()
    pendingRead = nil
  }

  func reload(
    scope: MobileTaskWorkspaceReadScope,
    isCurrent: @escaping @MainActor () -> Bool,
    read: @escaping @MainActor () async throws -> TaskWorkspaceSnapshot,
    describeError: @escaping @MainActor (Error) async -> String
  ) async {
    guard isActive(scope), isCurrent() else { return }
    pendingRead?.cancel()
    let request = UUID()
    requestID = request
    let operation = Task { @MainActor [weak self] in
      do {
        let next = try await read()
        guard let self, self.admits(request, scope: scope), isCurrent() else { return }
        self.loadedSnapshot = next
        self.failure = nil
      } catch is CancellationError {
        return
      } catch {
        guard let self, self.admits(request, scope: scope), isCurrent() else { return }
        let message = await describeError(error)
        guard self.admits(request, scope: scope), isCurrent() else { return }
        self.failure = message
      }
    }
    pendingRead = operation
    await withTaskCancellationHandler {
      await operation.value
    } onCancel: {
      operation.cancel()
    }
    if requestID == request { pendingRead = nil }
  }

  private func admits(_ request: UUID, scope: MobileTaskWorkspaceReadScope) -> Bool {
    requestID == request && self.scope == scope && !Task.isCancelled
  }
}
