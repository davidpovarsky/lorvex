import Foundation
import LorvexCore
import TaskVisualizationKit
import Testing
@testable import LorvexMobile

/// Hold only the visual adapter's original task read. All transitions and
/// reopened assertions use the original service and a temporary SQLite file.
@MainActor
struct MobileTaskWorkspaceActionScopeTests {
  @Test(.timeLimit(.minutes(1)))
  func heldOpenMoveCannotPauseAfterTheAccountChanges() async throws {
    let fixture = try VisualActionDatabase()
    defer { fixture.remove() }
    let task = try await fixture.core.createTask(TaskCreateDraft(title: "Active task", notes: "Keep notes"))
    _ = try await fixture.core.startTask(id: task.id)
    let original = try await fixture.core.loadTask(id: task.id)
    #expect(original.status == .inProgress)
    let scope = fixture.selectAccount("first")
    let revision = fixture.store.taskWorkspaceRevision
    let gate = fixture.holdRead(of: original)
    let pending = fixture.queueOpenMove(task.id, scope: scope, gate: gate)
    try await fixture.waitForRead(gate, pending: pending)

    fixture.store.taskWorkspacePreferences.accountDidChange("second")
    #expect(!scope.isCurrent(in: fixture.store))
    await gate.release()
    do { try await pending.value } catch is CancellationError {}

    let persisted = try await fixture.reopen().loadTask(id: task.id)
    #expect(persisted.status == .inProgress)
    #expect(persisted.notes == "Keep notes")
    #expect(fixture.store.taskCache.isEmpty)
    #expect(fixture.store.taskWorkspaceRevision == revision)
    #expect(fixture.store.errorMessage == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func heldOpenMoveCannotReopenAfterReturningToTheSameAccount() async throws {
    let fixture = try VisualActionDatabase()
    defer { fixture.remove() }
    let task = try await fixture.core.createTask(TaskCreateDraft(title: "Finished task", notes: "Keep notes"))
    _ = try await fixture.core.completeTask(id: task.id)
    let original = try await fixture.core.loadTask(id: task.id)
    #expect(original.status == .completed)
    let scope = fixture.selectAccount("first")
    let revision = fixture.store.taskWorkspaceRevision
    let gate = fixture.holdRead(of: original)
    let pending = fixture.queueOpenMove(task.id, scope: scope, gate: gate)
    try await fixture.waitForRead(gate, pending: pending)

    fixture.store.taskWorkspacePreferences.accountDidChange("second")
    fixture.store.taskWorkspacePreferences.accountDidChange("first")
    #expect(!scope.isCurrent(in: fixture.store))
    await gate.release()
    do { try await pending.value } catch is CancellationError {}

    let persisted = try await fixture.reopen().loadTask(id: task.id)
    #expect(persisted.status == .completed)
    #expect(persisted.notes == "Keep notes")
    #expect(fixture.store.taskCache.isEmpty)
    #expect(fixture.store.taskWorkspaceRevision == revision)
    #expect(fixture.store.errorMessage == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func currentAndDefaultCallersKeepCanonicalPauseAndReopenWrites() async throws {
    let fixture = try VisualActionDatabase()
    defer { fixture.remove() }
    let task = try await fixture.core.createTask(TaskCreateDraft(title: "Current task", notes: "Keep notes"))
    _ = try await fixture.core.startTask(id: task.id)
    let scope = fixture.selectAccount("first")

    try await fixture.moveOpen(task.id, scope: scope)
    #expect(try await fixture.reopen().loadTask(id: task.id).status == .open)
    #expect(fixture.store.taskCache[task.id]?.status == .open)

    _ = try await fixture.core.completeTask(id: task.id)
    // No held snapshot is installed here: the adapter must read the newly
    // completed record, then preserve the existing default-call API.
    try await fixture.store.performVisualTaskAction(.moveTask(taskID: task.id, laneID: "open"))
    let persisted = try await fixture.reopen().loadTask(id: task.id)
    #expect(persisted.status == .open)
    #expect(persisted.notes == "Keep notes")
    #expect(fixture.store.taskCache[task.id]?.status == .open)
    #expect(fixture.store.errorMessage == nil)
  }
}

@MainActor
private struct VisualActionDatabase {
  let path: URL
  let defaults: UserDefaults
  let defaultsName: String
  let core: SwiftLorvexCoreService
  let stub: StubCoreService
  let store: MobileStore
  let loadState = MobileTaskWorkspaceLoadState()

  init() throws {
    path = FileManager.default.temporaryDirectory
      .appending(path: "visual-action-scope-" + UUID().uuidString + ".sqlite")
    defaultsName = "visual-action-scope-" + UUID().uuidString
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

  func holdRead(of task: LorvexTask) -> VisualActionReadGate {
    let gate = VisualActionReadGate()
    // This is the original SQLite-loaded record, not an independently
    // generated task or a mutation stub. All writes still forward to core.
    stub.loadTaskOverride = task
    stub.loadTaskGate = { await gate.suspend() }
    return gate
  }

  func moveOpen(_ taskID: String, scope: MobileTaskWorkspaceReadScope) async throws {
    // Use the same captured scope predicate as the live visual host.
    try await store.performVisualTaskAction(.moveTask(taskID: taskID, laneID: "open")) { [store, loadState] in
      scope.isCurrent(in: store) && loadState.isActive(scope)
    }
  }

  func queueOpenMove(
    _ taskID: String, scope: MobileTaskWorkspaceReadScope, gate: VisualActionReadGate
  ) -> Task<Void, Error> {
    Task { @MainActor in
      do {
        try await moveOpen(taskID, scope: scope)
        await gate.actionFinished()
      } catch {
        await gate.actionFinished()
        throw error
      }
    }
  }

  func waitForRead(_ gate: VisualActionReadGate, pending: Task<Void, Error>) async throws {
    do { try await gate.waitForEntry() } catch {
      // An unexpected fixture failure must surface instead of leaving either
      // the test or a queued original operation waiting for an unread gate.
      await gate.release()
      _ = try? await pending.value
      throw error
    }
  }

  func reopen() -> SwiftLorvexCoreService {
    SwiftLorvexCoreService(databasePath: path.path, writeInitiatorDefault: "user")
  }

  func remove() {
    defaults.removePersistentDomain(forName: defaultsName)
    for suffix in ["", "-wal", "-shm"] {
      try? FileManager.default.removeItem(atPath: path.path + suffix)
    }
  }
}

private actor VisualActionReadGate {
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
