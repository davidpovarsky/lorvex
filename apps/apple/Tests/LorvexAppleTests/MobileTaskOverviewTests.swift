import Foundation
import GRDB
import LorvexCore
import TaskVisualizationKit
import Testing
@testable import LorvexMobile

/// These are new overview contracts against the original temporary SQLite
/// service. They do not repeat the existing workspace/editor acceptance suites.
@MainActor
struct MobileTaskOverviewTests {
  @Test(.timeLimit(.minutes(1)))
  func realPagePreservesBoundedMetadataTypedBucketsAndCanonicalOrder() async throws {
    let fixture = OverviewDatabase()
    defer { fixture.remove() }
    let open = try await fixture.core.createTask(TaskCreateDraft(title: "Open", priority: .p1))
    let started = try await fixture.core.createTask(TaskCreateDraft(title: "Started", priority: .p2))
    let someday = try await fixture.core.createTask(TaskCreateDraft(title: "Someday", priority: .p3))
    let done = try await fixture.core.createTask(TaskCreateDraft(title: "Done", priority: .p1))
    let cancelled = try await fixture.core.createTask(TaskCreateDraft(title: "Cancelled", priority: .p2))
    _ = try await fixture.core.startTask(id: started.id)
    _ = try await fixture.core.markTaskSomeday(id: someday.id)
    _ = try await fixture.core.completeTask(id: done.id)
    _ = try await fixture.core.cancelTask(id: cancelled.id)

    let small = try await MobileTaskOverviewProjection.read(from: fixture.core)
    #expect(small.sampleSize == 5)
    #expect(small.totalMatching == 5)
    #expect(!small.partial)
    #expect(small.actionableCount == 2)
    #expect(small.completedCount == 1)
    #expect(small.tasks(matching: .status(.open)).map(\.id) == [open.id])
    #expect(small.tasks(matching: .status(.inProgress)).map(\.id) == [started.id])
    #expect(small.tasks(matching: .status(.someday)).map(\.id) == [someday.id])
    #expect(small.tasks(matching: .status(.completed)).map(\.id) == [done.id])
    #expect(small.tasks(matching: .status(.cancelled)).map(\.id) == [cancelled.id])
    #expect(small.buckets(for: .status).map(\.count) == [1, 1, 1, 1, 1])
    #expect(small.buckets(for: .priority).map(\.count) == [2, 2, 1])
    let originalOpenQuery = try await fixture.core.listTasks(
      status: "open", listID: nil, priority: nil, text: nil, limit: 200, offset: 0)
    #expect(originalOpenQuery.tasks.map(\.id) == [open.id])
    let originalActionableQuery = try await fixture.core.listTasks(
      status: LorvexTask.Status.actionableFilter,
      listID: nil, priority: nil, text: nil, limit: 200, offset: 0)
    #expect(Set(originalActionableQuery.tasks.map(\.id)) == Set([open.id, started.id]))
    // A chart's exact .open bucket must not reuse the Core's actionable query.
    #expect(small.tasks(matching: .status(.open)).count != originalActionableQuery.tasks.count)

    for index in 0..<200 {
      _ = try await fixture.core.createTask(
        TaskCreateDraft(title: "Bounded overview \(index)", priority: .p3))
    }
    let control = try await fixture.reopen().listTasks(
      status: "all", listID: nil, priority: nil, text: nil, limit: 200, offset: 0)
    let projection = try await MobileTaskOverviewProjection.read(from: fixture.core)
    #expect(projection.tasks == control.tasks)
    #expect(projection.tasks(matching: nil) == control.tasks)
    #expect(projection.sampleSize == 200)
    #expect(projection.totalMatching == 205)
    #expect(projection.partial)
    #expect(projection.partial == control.truncated)
    #expect(projection.buckets(for: .status).reduce(0) { $0 + $1.count } == 200)
    #expect(projection.buckets(for: .priority).reduce(0) { $0 + $1.count } == 200)
    #expect(projection.tasks(matching: .priority(.p1)) == control.tasks.filter { $0.priority == .p1 })
    #expect(fixture.store.taskCache.isEmpty)
  }

  @Test(.timeLimit(.minutes(1)))
  func originalWritesAndExternalEditsRefreshTheLiveProjectionAndReopenDurably() async throws {
    let fixture = OverviewDatabase()
    defer { fixture.remove() }
    let scope = fixture.selectAccount(nil)
    await fixture.reload(scope)
    #expect(fixture.loadState.projection(for: scope)?.tasks.isEmpty == true)
    let initialKey = MobileTaskWorkspaceReadKey(
      scope: scope, revision: fixture.store.taskWorkspaceRevision)

    let task = try await fixture.store.createPlannedTask(
      TaskCreateDraft(title: "Created in overview", notes: "Retained notes", priority: .p3))
    #expect(
      initialKey
        != MobileTaskWorkspaceReadKey(
          scope: scope, revision: fixture.store.taskWorkspaceRevision))
    await fixture.reload(scope)
    #expect(fixture.loadState.projection(for: scope)?.tasks(matching: .priority(.p3)).map(\.id) == [task.id])

    let peer = fixture.reopen()
    let beforePeer = fixture.store.taskWorkspaceRevision
    _ = try await peer.updateTask(
      TaskUpdateDraft(id: task.id, title: "Edited by another original Core connection", priority: .p1))
    // Unit tests do not enable the app's global database-change notifier.
    // Explicit refresh must still see this edit without a tool-result snapshot.
    #expect(fixture.store.taskWorkspaceRevision == beforePeer)
    await fixture.reload(scope)
    let edited = try #require(fixture.loadState.projection(for: scope)?.tasks.first)
    #expect(edited.id == task.id)
    #expect(edited.title == "Edited by another original Core connection")
    #expect(edited.priority == .p1)
    #expect(edited.notes == "Retained notes")
    await fixture.store.refresh()
    #expect(fixture.store.taskWorkspaceRevision != beforePeer)

    try await fixture.store.performVisualTaskAction(.moveTask(taskID: task.id, laneID: "completed"))
    await fixture.reload(scope)
    #expect(fixture.loadState.projection(for: scope)?.completedCount == 1)
    #expect(fixture.loadState.projection(for: scope)?.tasks(matching: .status(.open)).isEmpty == true)
    try await fixture.store.performVisualTaskAction(.moveTask(taskID: task.id, laneID: "open"))
    await fixture.reload(scope)
    #expect(fixture.loadState.projection(for: scope)?.tasks(matching: .status(.open)).map(\.id) == [task.id])
    let persisted = try await fixture.reopen().loadTask(id: task.id)
    #expect(persisted.status == .open)
    #expect(persisted.title == edited.title)
    #expect(persisted.notes == "Retained notes")
    #expect(persisted.priority == .p1)
  }

  @Test(.timeLimit(.minutes(1)))
  func lateRealPageCannotPublishAfterAccountGenerationABA() async throws {
    let fixture = OverviewDatabase()
    defer { fixture.remove() }
    _ = try await fixture.core.createTask(TaskCreateDraft(title: "Earlier page"))
    let oldScope = fixture.selectAccount("first")
    let oldGate = OverviewReadGate()
    let pending = fixture.heldRead(oldScope, gate: oldGate)
    let (newScope, current) = try await withOverviewGate(oldGate, pending: pending) {
      fixture.store.taskWorkspacePreferences.accountDidChange("second")
      let newScope = fixture.selectAccount("first")
      #expect(newScope != oldScope)
      #expect(!oldScope.isCurrent(in: fixture.store))
      let newTask = try await fixture.core.createTask(TaskCreateDraft(title: "Current page"))
      await fixture.reload(newScope)
      let current = try #require(fixture.loadState.projection(for: newScope))
      #expect(current.tasks.contains { $0.id == newTask.id })
      return (newScope, current)
    }

    #expect(fixture.loadState.projection(for: oldScope) == nil)
    #expect(fixture.loadState.projection(for: newScope) == current)
    #expect(fixture.loadState.error(for: newScope) == nil)
    #expect(fixture.store.taskCache.isEmpty)
    #expect(try await fixture.diagnostics().isEmpty)
  }

  @Test(.timeLimit(.minutes(1)))
  func newestRefreshWinsAndCancelledRealReadCannotReplaceIt() async throws {
    let fixture = OverviewDatabase()
    defer { fixture.remove() }
    _ = try await fixture.core.createTask(TaskCreateDraft(title: "First page"))
    let scope = fixture.selectAccount(nil)
    let oldGate = OverviewReadGate()
    let oldRead = fixture.heldRead(scope, gate: oldGate)
    let accepted = try await withOverviewGate(oldGate, pending: oldRead) {
      let newest = try await fixture.core.createTask(TaskCreateDraft(title: "Newest page"))
      await fixture.reload(scope)
      let accepted = try #require(fixture.loadState.projection(for: scope))
      #expect(accepted.tasks.contains { $0.id == newest.id })
      return accepted
    }
    #expect(fixture.loadState.projection(for: scope) == accepted)

    let cancelledTask = try await fixture.core.createTask(TaskCreateDraft(title: "Cancelled read page"))
    let cancelledGate = OverviewReadGate()
    let cancelledRead = fixture.heldRead(scope, gate: cancelledGate)
    try await withOverviewGate(cancelledGate, pending: cancelledRead) {
      fixture.loadState.cancel()
    }
    #expect(fixture.loadState.projection(for: scope) == accepted)
    #expect(fixture.loadState.projection(for: scope)?.tasks.contains { $0.id == cancelledTask.id } == false)
    #expect(!fixture.loadState.isLoading(for: scope))
    #expect(fixture.loadState.error(for: scope) == nil)
    #expect(try await fixture.diagnostics().isEmpty)
  }

  @Test(.timeLimit(.minutes(1)))
  func failedReadUsesOriginalDiagnosticSinkAndRetryClearsOnlyTheTransientFailure() async throws {
    let fixture = OverviewDatabase()
    defer { fixture.remove() }
    _ = try await fixture.core.createTask(TaskCreateDraft(title: "Keep visible task"))
    let scope = fixture.selectAccount(nil)
    await fixture.reload(scope)
    let accepted = try #require(fixture.loadState.projection(for: scope))
    // Only the read error is injected. Diagnostics use the real original Core.
    await fixture.loadState.reload(
      scope: scope, isCurrent: { scope.isCurrent(in: fixture.store) },
      read: {
        throw DatabaseError(
          resultCode: .SQLITE_BUSY,
          message: "database is locked at /private/overview-fixture.sqlite")
      },
      describeError: { error in
        await fixture.store.userFacingBannerMessage(for: error, source: OverviewDatabase.diagnosticSource)
      })
    #expect(fixture.loadState.projection(for: scope) == accepted)
    #expect(fixture.loadState.error(for: scope) == fixture.store.userFacingErrorCopy.somethingWentWrong)
    let entries = try await fixture.diagnostics()
    #expect(entries.count == 1)
    #expect(entries.first?.origin == OverviewDatabase.diagnosticSource)
    #expect(entries.first?.details?.contains("overview-fixture.sqlite") == true)
    #expect(fixture.loadState.error(for: scope)?.contains("overview-fixture.sqlite") == false)
    #expect(fixture.store.errorMessage == nil)

    await fixture.loadState.reload(
      scope: scope, isCurrent: { scope.isCurrent(in: fixture.store) },
      read: { throw CancellationError() },
      describeError: { _ in
        Issue.record("Cancellation must not enter the diagnostic mapper")
        return "Unexpected mapper"
      })
    #expect(try await fixture.diagnostics().count == 1)
    await fixture.reload(scope)
    #expect(fixture.loadState.error(for: scope) == nil)
    #expect(fixture.loadState.projection(for: scope) == accepted)
  }

  @Test(.timeLimit(.minutes(1)))
  func lateDiagnosticCopyCannotPublishIntoTheReplacementAccount() async throws {
    let fixture = OverviewDatabase()
    defer { fixture.remove() }
    let oldScope = fixture.selectAccount("first")
    let gate = OverviewReadGate()
    let pending = Task { @MainActor in
      await fixture.loadState.reload(
        scope: oldScope, isCurrent: { oldScope.isCurrent(in: fixture.store) },
        read: { throw DatabaseError(resultCode: .SQLITE_BUSY, message: "held overview read") },
        describeError: { error in
          let copy = await fixture.store.userFacingBannerMessage(
            for: error, source: OverviewDatabase.diagnosticSource)
          await gate.suspend()
          return copy
        })
      await gate.finished()
    }
    let (currentScope, taskID) = try await withOverviewGate(gate, pending: pending) {
      // The diagnostic was already dispatched while the old account was valid.
      #expect(try await fixture.diagnostics().count == 1)
      let currentScope = fixture.selectAccount("second")
      let task = try await fixture.core.createTask(TaskCreateDraft(title: "Replacement account view"))
      await fixture.reload(currentScope)
      return (currentScope, task.id)
    }
    #expect(fixture.loadState.error(for: currentScope) == nil)
    #expect(fixture.loadState.projection(for: currentScope)?.tasks.map(\.id) == [taskID])
    #expect(fixture.store.errorMessage == nil)
  }
}

@MainActor
private struct OverviewDatabase {
  static let diagnosticSource = "ios.hanlin.dashboard.read"
  let path: URL
  let defaultsName: String
  let defaults: UserDefaults
  let core: SwiftLorvexCoreService
  let store: MobileStore
  let loadState = MobileTaskOverviewLoadState()

  init() {
    path = FileManager.default.temporaryDirectory
      .appending(path: "live-overview-" + UUID().uuidString + ".sqlite")
    defaultsName = "live-overview-" + UUID().uuidString
    defaults = UserDefaults(suiteName: defaultsName)!
    core = SwiftLorvexCoreService(databasePath: path.path, writeInitiatorDefault: "user")
    store = MobileStore(core: core, defaults: defaults)
  }

  func selectAccount(_ accountID: String?) -> MobileTaskWorkspaceReadScope {
    store.taskWorkspacePreferences.accountDidChange(accountID)
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: accountID)
    loadState.select(scope)
    return scope
  }

  func reload(_ scope: MobileTaskWorkspaceReadScope) async {
    await loadState.reload(
      scope: scope, isCurrent: { scope.isCurrent(in: store) && loadState.isActive(scope) },
      read: { try await MobileTaskOverviewProjection.read(from: core) },
      describeError: { error in
        await store.userFacingBannerMessage(for: error, source: Self.diagnosticSource)
      })
  }

  func heldRead(_ scope: MobileTaskWorkspaceReadScope, gate: OverviewReadGate) -> Task<Void, Never> {
    Task { @MainActor in
      await loadState.reload(
        scope: scope, isCurrent: { scope.isCurrent(in: store) && loadState.isActive(scope) },
        read: {
          let actualPage = try await MobileTaskOverviewProjection.read(from: core)
          // Intentionally finish this captured real page after cancellation,
          // proving publication admission rather than a cooperative mock.
          await gate.suspend()
          return actualPage
        },
        describeError: { error in
          await store.userFacingBannerMessage(for: error, source: Self.diagnosticSource)
        })
      await gate.finished()
    }
  }

  func reopen() -> SwiftLorvexCoreService {
    SwiftLorvexCoreService(databasePath: path.path, writeInitiatorDefault: "user")
  }

  func diagnostics() async throws -> [RecentLogEntry] {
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

/// A failing setup/assertion must settle the deliberately noncooperative read
/// before the fixture's database cleanup, as must the successful path.
@MainActor
private func withOverviewGate<Value>(
  _ gate: OverviewReadGate, pending: Task<Void, Never>,
  operation: @MainActor () async throws -> Value
) async throws -> Value {
  do {
    try await gate.waitForEntry()
    let value = try await operation()
    await gate.release()
    await pending.value
    return value
  } catch {
    await gate.release()
    await pending.value
    throw error
  }
}

private actor OverviewReadGate {
  private var entered = false
  private var released = false
  private var actionFinished = false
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
    if actionFinished { throw GateFailure.finishedBeforeRead }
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

  func finished() {
    actionFinished = true
    if !entered {
      let waiters = entryWaiters.values
      entryWaiters = [:]
      for waiter in waiters { waiter.resume(throwing: GateFailure.finishedBeforeRead) }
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

  private enum GateFailure: Error { case finishedBeforeRead }
}
