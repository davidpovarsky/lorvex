import Foundation
import Observation

/// View-owned reads only. No task copy is persisted, and no Store cache is
/// populated by an obsolete overview request.
@MainActor
@Observable
final class MobileTaskOverviewLoadState {
  private var scope: MobileTaskWorkspaceReadScope?
  private var projection: MobileTaskOverviewProjection?
  private var failure: String?
  private var loading = false
  @ObservationIgnored private var requestID: UUID?
  @ObservationIgnored private var pendingRead: Task<Void, Never>?

  func projection(for scope: MobileTaskWorkspaceReadScope) -> MobileTaskOverviewProjection? {
    self.scope == scope ? projection : nil
  }

  func error(for scope: MobileTaskWorkspaceReadScope) -> String? {
    self.scope == scope ? failure : nil
  }

  func isLoading(for scope: MobileTaskWorkspaceReadScope) -> Bool {
    self.scope == scope && loading
  }

  func isActive(_ scope: MobileTaskWorkspaceReadScope) -> Bool {
    self.scope == scope
  }

  func select(_ scope: MobileTaskWorkspaceReadScope) {
    guard self.scope != scope else { return }
    cancel()
    self.scope = scope
    projection = nil
    failure = nil
  }

  func cancel() {
    requestID = nil
    pendingRead?.cancel()
    pendingRead = nil
    loading = false
  }

  func reload(
    scope: MobileTaskWorkspaceReadScope,
    isCurrent: @escaping @MainActor () -> Bool,
    read: @escaping @MainActor () async throws -> MobileTaskOverviewProjection,
    describeError: @escaping @MainActor (Error) async -> String
  ) async {
    guard isActive(scope), isCurrent(), !Task.isCancelled else { return }
    pendingRead?.cancel()
    let request = UUID()
    requestID = request
    loading = true
    let operation = Task { @MainActor [weak self] in
      do {
        try Task.checkCancellation()
        let next = try await read()
        guard let self, self.admits(request, scope: scope), isCurrent() else { return }
        self.projection = next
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
    if requestID == request {
      pendingRead = nil
      loading = false
    }
  }

  private func admits(_ request: UUID, scope: MobileTaskWorkspaceReadScope) -> Bool {
    requestID == request && self.scope == scope && !Task.isCancelled
  }
}
