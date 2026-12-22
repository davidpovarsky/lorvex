import Foundation
import GRDB
import LorvexCore
import TaskVisualizationKit
import Testing
@testable import LorvexMobile

/// The read failure is either produced by the original SQLite service or
/// explicitly injected before a read. Diagnostics always use the original
/// service and are checked after opening the same database again.
@MainActor
struct MobileTaskWorkspaceActionErrorTests {
  @Test(.timeLimit(.minutes(1)))
  func missingTaskReadUsesSafeCopyAndPersistsOriginalDiagnostic() async throws {
    let fixture = VisualActionErrorDatabase()
    defer { fixture.remove() }
    let task = try await fixture.core.createTask(
      TaskCreateDraft(title: "Unchanged task", notes: "Keep notes"))
    let scope = fixture.selectAccount("first")
    let revision = fixture.store.taskWorkspaceRevision
    let missingID = "0192f3a1-7c4b-7def-9abc-1234567890ab"

    // No read-error injection: this lookup fails in the original SQLite core.
    let error = try #require(await fixture.failureOpening(missingID, scope: scope))
    #expect(error is MobileTaskWorkspaceActionError)
    #expect(error.localizedDescription == fixture.store.userFacingErrorCopy.itemNoLongerExists)
    #expect(!error.localizedDescription.contains(missingID))
    let entries = try await fixture.reopenedDiagnostics()
    let entry = try #require(entries.first { $0.origin == VisualActionErrorDatabase.diagnosticSource })
    #expect(entry.level == .error)
    let originalDetail = try #require(LorvexCoreError.taskNotFound.errorDescription)
    #expect(entry.details == originalDetail)
    #expect(entries.filter { $0.origin == VisualActionErrorDatabase.diagnosticSource }.count == 1)
    #expect(try await fixture.reopen().loadTask(id: task.id).notes == "Keep notes")
    #expect(fixture.store.taskCache.isEmpty)
    #expect(fixture.store.taskWorkspaceRevision == revision)
    #expect(fixture.store.errorMessage == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func injectedDatabaseReadErrorUsesGenericCopyAndRealDiagnosticSink() async throws {
    let fixture = VisualActionErrorDatabase()
    defer { fixture.remove() }
    let task = try await fixture.core.createTask(
      TaskCreateDraft(title: "Active task", notes: "Keep notes"))
    _ = try await fixture.core.startTask(id: task.id)
    let scope = fixture.selectAccount("first")
    let revision = fixture.store.taskWorkspaceRevision
    // Inject the GRDB failure only. Do not damage or replace the real database
    // that receives the diagnostic and retains the original task.
    fixture.stub.loadTaskError = DatabaseError(
      resultCode: .SQLITE_BUSY, message: "database is locked at /private/visual-error-fixture.sqlite",
      sql: "SELECT private_column FROM visual_error_fixture")

    let error = try #require(await fixture.failureOpening(task.id, scope: scope))
    #expect(error is MobileTaskWorkspaceActionError)
    #expect(error.localizedDescription == fixture.store.userFacingErrorCopy.somethingWentWrong)
    #expect(!error.localizedDescription.contains("SELECT"))
    #expect(!error.localizedDescription.contains("visual-error-fixture.sqlite"))
    let entries = try await fixture.reopenedDiagnostics()
    let entry = try #require(entries.first { $0.origin == VisualActionErrorDatabase.diagnosticSource })
    #expect(entry.level == .error)
    #expect(entry.details?.contains("database is locked") == true)
    #expect(entry.details?.contains("visual_error_fixture") == true)
    #expect(entries.filter { $0.origin == VisualActionErrorDatabase.diagnosticSource }.count == 1)
    #expect(try await fixture.reopen().loadTask(id: task.id).status == .inProgress)
    #expect(fixture.store.taskCache.isEmpty)
    #expect(fixture.store.taskWorkspaceRevision == revision)
    #expect(fixture.store.errorMessage == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func heldReadFailureAfterAccountChangeCancelsWithoutDiagnosticOrPublication() async throws {
    let fixture = VisualActionErrorDatabase()
    defer { fixture.remove() }
    let task = try await fixture.core.createTask(
      TaskCreateDraft(title: "Active task", notes: "Keep notes"))
    _ = try await fixture.core.startTask(id: task.id)
    let scope = fixture.selectAccount("first")
    let revision = fixture.store.taskWorkspaceRevision
    fixture.stub.loadTaskError = DatabaseError(
      resultCode: .SQLITE_BUSY, message: "database is locked in stale visual read")
    let gate = VisualActionErrorReadGate()
    fixture.stub.loadTaskGate = { await gate.suspend() }
    let pending = Task { @MainActor in
      do {
        try await fixture.moveOpen(task.id, scope: scope)
        await gate.actionFinished()
      } catch {
        await gate.actionFinished()
        throw error
      }
    }
    do { try await gate.waitForEntry() } catch {
      await gate.release()
      _ = try? await pending.value
      throw error
    }

    fixture.store.taskWorkspacePreferences.accountDidChange("second")
    #expect(!scope.isCurrent(in: fixture.store))
    await gate.release()
    do {
      try await pending.value
      Issue.record("The expired read must cancel instead of succeeding.")
    } catch {
      #expect(error is CancellationError)
    }

    #expect(try await fixture.reopenedDiagnostics().isEmpty)
    let persisted = try await fixture.reopen().loadTask(id: task.id)
    #expect(persisted.status == .inProgress)
    #expect(persisted.notes == "Keep notes")
    #expect(fixture.store.taskCache.isEmpty)
    #expect(fixture.store.taskWorkspaceRevision == revision)
    #expect(fixture.store.errorMessage == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func cancelledReadRemainsCancellationWithoutDiagnostic() async throws {
    let fixture = VisualActionErrorDatabase()
    defer { fixture.remove() }
    let task = try await fixture.core.createTask(TaskCreateDraft(title: "Current task"))
    let scope = fixture.selectAccount("first")
    let revision = fixture.store.taskWorkspaceRevision
    fixture.stub.loadTaskError = CancellationError()

    let error = try #require(await fixture.failureOpening(task.id, scope: scope))
    #expect(error is CancellationError)
    #expect(!(error is MobileTaskWorkspaceActionError))
    #expect(try await fixture.reopenedDiagnostics().isEmpty)
    #expect(try await fixture.reopen().loadTask(id: task.id).status == .open)
    #expect(fixture.store.taskCache.isEmpty)
    #expect(fixture.store.taskWorkspaceRevision == revision)
    #expect(fixture.store.errorMessage == nil)
  }
}

@MainActor
private struct VisualActionErrorDatabase {
  static let diagnosticSource = "ios.task_workspace.action_failed"
  let path: URL
  let defaults: UserDefaults
  let defaultsName: String
  let core: SwiftLorvexCoreService
  let stub: StubCoreService
  let store: MobileStore
  let loadState = MobileTaskWorkspaceLoadState()

  init() {
    path = FileManager.default.temporaryDirectory
      .appending(path: "visual-action-error-" + UUID().uuidString + ".sqlite")
    defaultsName = "visual-action-error-" + UUID().uuidString
    defaults = UserDefaults(suiteName: defaultsName)!
    core = SwiftLorvexCoreService(databasePath: path.path, writeInitiatorDefault: "user")
    stub = StubCoreService(preview: core)
    store = MobileStore(core: stub, defaults: defaults)
  }

  func selectAccount(_ accountID: String) -> MobileTaskWorkspaceReadScope {
    store.taskWorkspacePreferences.accountDidChange(accountID)
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: accountID)
    loadState.select(scope)
    return scope
  }

  func moveOpen(_ taskID: String, scope: MobileTaskWorkspaceReadScope) async throws {
    try await store.performVisualTaskAction(.moveTask(taskID: taskID, laneID: "open")) { [store, loadState] in
      scope.isCurrent(in: store) && loadState.isActive(scope)
    }
  }

  func failureOpening(_ taskID: String, scope: MobileTaskWorkspaceReadScope) async -> (any Error)? {
    do { try await moveOpen(taskID, scope: scope); return nil } catch { return error }
  }

  func reopen() -> SwiftLorvexCoreService {
    SwiftLorvexCoreService(databasePath: path.path, writeInitiatorDefault: "user")
  }

  func reopenedDiagnostics() async throws -> [RecentLogEntry] {
    try await reopen().loadRecentLogs(
      limit: 50, offset: 0, since: nil, levels: nil, sources: ["error_log"], redact: false
    ).entries
  }

  func remove() {
    defaults.removePersistentDomain(forName: defaultsName)
    for suffix in ["", "-wal", "-shm"] {
      try? FileManager.default.removeItem(atPath: path.path + suffix)
    }
  }
}

private actor VisualActionErrorReadGate {
  private var entered = false
  private var released = false
  private var finished = false
  private var entryWaiters: [UUID: CheckedContinuation<Void, Error>] = [:]
  private var blocked: [CheckedContinuation<Void, Never>] = []

  func suspend() async {
    entered = true
    let waiters = entryWaiters.values
    entryWaiters = [:]
    for waiter in waiters { waiter.resume() }
    if released { return }
    await withCheckedContinuation { blocked.append($0) }
  }

  func waitForEntry() async throws {
    try Task.checkCancellation()
    if entered { return }
    if finished { throw GateFailure.actionFinishedBeforeRead }
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        if Task.isCancelled {
          continuation.resume(throwing: CancellationError())
        } else {
          entryWaiters[id] = continuation
        }
      }
    } onCancel: {
      Task { await self.cancelEntryWaiter(id) }
    }
  }

  func actionFinished() {
    finished = true
    if !entered {
      let waiters = entryWaiters.values
      entryWaiters = [:]
      for waiter in waiters { waiter.resume(throwing: GateFailure.actionFinishedBeforeRead) }
    }
  }

  func release() {
    released = true
    let waiters = blocked
    blocked = []
    for waiter in waiters { waiter.resume() }
  }

  private func cancelEntryWaiter(_ id: UUID) {
    entryWaiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
  }

  private enum GateFailure: Error { case actionFinishedBeforeRead }
}
