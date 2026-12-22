import Foundation
import LorvexCore
import TaskVisualizationKit
import Testing
@testable import LorvexMobile

@MainActor
struct MobileTaskWorkspaceLoadStateTests {
  private func store() throws -> MobileStore {
    MobileStore(
      core: try SwiftLorvexCoreService.inMemory(),
      defaults: UserDefaults(suiteName: "visual-load-" + UUID().uuidString)!)
  }

  private func snapshot(_ title: String) -> TaskWorkspaceSnapshot {
    TaskWorkspaceSnapshot(title: title, tasks: [], lanes: [])
  }

  @Test func scopeChangesHideOldContentBeforeTheNextReadStarts() async throws {
    let store = try store()
    let old = MobileTaskWorkspaceReadScope(store: store, accountID: nil)
    let state = MobileTaskWorkspaceLoadState()
    state.select(old)
    await state.reload(
      scope: old, isCurrent: { true }, read: { snapshot("Original") },
      describeError: { _ in "Unexpected" })
    #expect(state.snapshot(for: old)?.title == "Original")

    let rooted = MobileTaskWorkspaceReadScope(store: store, accountID: nil, rootTaskID: "same")
    let listed = MobileTaskWorkspaceReadScope(store: store, accountID: nil, listID: "same")
    #expect(rooted != listed)
    #expect(state.snapshot(for: rooted) == nil)
    #expect(state.snapshot(for: listed) == nil)
    let otherStore = try self.store()
    let other = MobileTaskWorkspaceReadScope(store: otherStore, accountID: nil)
    #expect(other != old)
    #expect(state.snapshot(for: other) == nil)
    state.select(rooted)
    #expect(state.snapshot(for: old) == nil)
    #expect(state.snapshot(for: rooted) == nil)
    #expect(
      MobileTaskWorkspaceReadKey(scope: rooted, revision: 1)
        != MobileTaskWorkspaceReadKey(scope: rooted, revision: 2))
  }

  @Test(.timeLimit(.minutes(1)))
  func lateSuccessFromThePreviousScopeCannotReplaceTheCurrentWorkspace() async throws {
    let store = try store()
    let old = MobileTaskWorkspaceReadScope(store: store, accountID: nil, listID: "first")
    let current = MobileTaskWorkspaceReadScope(store: store, accountID: nil, listID: "second")
    let state = MobileTaskWorkspaceLoadState()
    let gate = WorkspaceReadGate()
    state.select(old)
    let pending = Task {
      await state.reload(
        scope: old, isCurrent: { true },
        read: {
          await gate.suspend()
          return snapshot("Old delayed list")
        }, describeError: { _ in "Old error" })
    }
    try await gate.waitForEntry()
    state.select(current)
    await state.reload(
      scope: current, isCurrent: { true }, read: { snapshot("Current list") },
      describeError: { _ in "Unexpected" })
    await gate.release()
    await pending.value
    #expect(state.snapshot(for: current)?.title == "Current list")
    #expect(state.snapshot(for: old) == nil)
    #expect(state.error(for: current) == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func aSupersededReadCannotReplaceNewDataWithItsFailure() async throws {
    let store = try store()
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: nil)
    let state = MobileTaskWorkspaceLoadState()
    let gate = WorkspaceReadGate()
    state.select(scope)
    let pending = Task {
      await state.reload(
        scope: scope, isCurrent: { true },
        read: {
          await gate.suspend()
          throw WorkspaceReadFailure.failed
        }, describeError: { _ in "Obsolete failure" })
    }
    try await gate.waitForEntry()
    await state.reload(
      scope: scope, isCurrent: { true }, read: { snapshot("Fresh") },
      describeError: { _ in "Unexpected" })
    await gate.release()
    await pending.value
    #expect(state.snapshot(for: scope)?.title == "Fresh")
    #expect(state.error(for: scope) == nil)
  }

  @Test func currentReadFailureKeepsDataAndShowsTheRealErrorUntilRecovery() async throws {
    let store = try store()
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: nil)
    let state = MobileTaskWorkspaceLoadState()
    state.select(scope)
    await state.reload(
      scope: scope, isCurrent: { true }, read: { snapshot("Saved") },
      describeError: { _ in "Unexpected" })
    await state.reload(
      scope: scope, isCurrent: { true }, read: { throw WorkspaceReadFailure.failed },
      describeError: { _ in "Current read unavailable" })
    #expect(state.snapshot(for: scope)?.title == "Saved")
    #expect(state.error(for: scope) == "Current read unavailable")
    await state.reload(
      scope: scope, isCurrent: { true }, read: { snapshot("Recovered") },
      describeError: { _ in "Unexpected" })
    #expect(state.snapshot(for: scope)?.title == "Recovered")
    #expect(state.error(for: scope) == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func delayedErrorFormattingCannotPublishIntoANewScope() async throws {
    let store = try store()
    let old = MobileTaskWorkspaceReadScope(store: store, accountID: nil)
    let current = MobileTaskWorkspaceReadScope(store: store, accountID: nil, rootTaskID: "root")
    let state = MobileTaskWorkspaceLoadState()
    let gate = WorkspaceReadGate()
    state.select(old)
    let pending = Task {
      await state.reload(
        scope: old, isCurrent: { true }, read: { throw WorkspaceReadFailure.failed },
        describeError: { _ in
          await gate.suspend(); return "Previous scope error"
        })
    }
    try await gate.waitForEntry()
    state.select(current)
    await state.reload(
      scope: current, isCurrent: { true }, read: { snapshot("Root") },
      describeError: { _ in "Unexpected" })
    await gate.release()
    await pending.value
    #expect(state.error(for: current) == nil)
    #expect(state.snapshot(for: current)?.title == "Root")
  }

  @Test(.timeLimit(.minutes(1)))
  func cancellingTheViewTaskCancelsItsManagedRead() async throws {
    let store = try store()
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: nil)
    let state = MobileTaskWorkspaceLoadState()
    let gate = WorkspaceReadGate()
    state.select(scope)
    let pending = Task {
      await state.reload(
        scope: scope, isCurrent: { true },
        read: {
          await gate.suspend()
          return snapshot("Cancelled")
        }, describeError: { _ in "Unexpected" })
    }
    try await gate.waitForEntry()
    pending.cancel()
    await gate.release()
    await pending.value
    #expect(state.snapshot(for: scope) == nil)
    #expect(state.error(for: scope) == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func returningToTheSameAccountRejectsADelayedReadBeforeItCachesTasks() async throws {
    let core = StubCoreService(preview: try SwiftLorvexCoreService.inMemory())
    core.dependencyGraphProvider = { [preview = core.preview] rootTaskID, listID, includeInactive in
      try await preview.getDependencyGraph(
        rootTaskID: rootTaskID, listID: listID, includeInactive: includeInactive)
    }
    let task = try await core.preview.createTask(TaskCreateDraft(title: "Previous account task"))
    let store = MobileStore(core: core)
    let preferences = store.taskWorkspacePreferences
    preferences.accountDidChange("first")
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: "first")
    let gate = WorkspaceReadGate()
    core.listTasksGate = { await gate.suspend() }
    let read = Task {
      try await store.loadVisualTaskWorkspace(isCurrentScope: { scope.isCurrent(in: store) })
    }
    try await gate.waitForEntry()
    preferences.accountDidChange("second")
    preferences.accountDidChange("first")
    #expect(!scope.isCurrent(in: store))
    await gate.release()
    do {
      _ = try await read.value
      Issue.record("A superseded account read must be cancelled before cache publication")
    } catch is CancellationError {
      // The account generation changed even though its public identifier returned.
    }
    #expect(store.taskCache[task.id] == nil)
    #expect(store.taskCache.isEmpty)
    core.listTasksGate = nil
    let current = MobileTaskWorkspaceReadScope(store: store, accountID: "first")
    let loaded = try await store.loadVisualTaskWorkspace(isCurrentScope: { current.isCurrent(in: store) })
    #expect(loaded.tasks.map(\.id) == [task.id])
    #expect(store.taskCache[task.id]?.title == task.title)
  }

  @Test func anAlreadyInvalidScopeDoesNotReadOrPopulateTheStore() async throws {
    let core = StubCoreService(preview: try SwiftLorvexCoreService.inMemory())
    let store = MobileStore(core: core)
    do {
      _ = try await store.loadVisualTaskWorkspace(isCurrentScope: { false })
      Issue.record("An inactive scope must not read tasks")
    } catch is CancellationError {}
    #expect(core.listTasksCallCount == 0)
    #expect(store.taskCache.isEmpty)
  }

  @Test func existingUndoRestoresAVisualCompletionInTheCanonicalStore() async throws {
    let path = FileManager.default.temporaryDirectory
      .appending(path: "visual-undo-" + UUID().uuidString + ".sqlite")
    defer {
      for suffix in ["", "-wal", "-shm"] {
        try? FileManager.default.removeItem(atPath: path.path + suffix)
      }
    }
    let core = SwiftLorvexCoreService(databasePath: path.path, writeInitiatorDefault: "user")
    let store = MobileStore(core: core)
    let task = try await core.createTask(TaskCreateDraft(title: "Visual undo", notes: "Keep these notes"))
    try await store.performVisualTaskAction(.setCompleted(taskID: task.id, completed: true))
    #expect(try await core.loadTask(id: task.id).status == .completed)
    #expect(store.undoOffer != nil)
    await store.performUndoOffer()
    #expect(store.undoOffer == nil)
    let reopened = SwiftLorvexCoreService(databasePath: path.path, writeInitiatorDefault: "user")
    let saved = try await reopened.loadTask(id: task.id)
    #expect(saved.status == .open)
    #expect(saved.notes == "Keep these notes")
    #expect(try await store.loadVisualTaskWorkspace().tasks.first { $0.id == task.id }?.isCompleted == false)
  }
}

private enum WorkspaceReadFailure: Error { case failed }

private actor WorkspaceReadGate {
  private var entered = false
  private var entryWaiters: [UUID: CheckedContinuation<Void, Error>] = [:]
  private var blocked: CheckedContinuation<Void, Never>?

  func suspend() async {
    entered = true
    let waiters = entryWaiters.values
    entryWaiters = [:]
    for waiter in waiters { waiter.resume() }
    await withCheckedContinuation { blocked = $0 }
  }

  func waitForEntry() async throws {
    try Task.checkCancellation()
    if entered { return }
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

  private func cancelEntryWaiter(_ id: UUID) {
    entryWaiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
  }

  func release() {
    blocked?.resume()
    blocked = nil
  }
}
