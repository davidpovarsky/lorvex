import Foundation
import LorvexCore
import Testing

@testable import LorvexMobile

/// The original mutation lease remains held across an admission read. Only a
/// caller's explicit pre-write revocation may discard that operation silently.
/// These exercise the real store wrapper and a real in-memory canonical Core.
@Suite("Mobile store: predispatch admission", .serialized)
@MainActor
struct MobileStoreMutationAdmissionTests {
  private struct Fixture {
    let core: SwiftLorvexCoreService
    let stub: StubCoreService
    let store: MobileStore
    let task: LorvexTask
  }

  private func fixture() async throws -> Fixture {
    let core = try makeInMemoryCore()
    let task = try await core.createTask(title: "Keep the saved task", notes: "Original notes")
    let stub = StubCoreService(preview: core)
    let store = MobileStore(core: stub)
    await store.refresh()
    #expect(await store.refreshTaskForRoute(task.id))
    return Fixture(core: core, stub: stub, store: store, task: task)
  }

  private func diagnostics(_ core: SwiftLorvexCoreService) async throws -> [RecentLogEntry] {
    try await core.loadRecentLogs(
      limit: 200, offset: 0, since: nil, levels: nil, sources: ["error_log"], redact: true
    ).entries
  }

  @Test(
    "A revoked admission keeps current presentation, stored data and diagnostics",
    arguments: [false, true])
  func revocationHasNoPublication(unscoped: Bool) async throws {
    let f = try await fixture()
    let cached = try #require(f.store.resolveTask(f.task.id))
    try await f.core.appendDiagnosticLog(
      source: "admission.control", level: "error", message: "Keep this existing diagnostic",
      details: "Already present before the admission")
    let logs = try await diagnostics(f.core)
    let todayReads = f.stub.loadTodayCallCount
    f.store.errorMessage = "Keep the current surface's error"

    let accepted = await f.store.mutateTaskReturningTask(
      id: unscoped ? nil : f.task.id, publication: .deferred
    ) {
      throw MobileStore.TaskMutationAdmissionError.revokedBeforeDispatch
    }

    #expect(!accepted)
    #expect(f.store.errorMessage == "Keep the current surface's error")
    #expect(f.stub.loadTodayCallCount == todayReads)
    #expect(f.store.resolveTask(f.task.id) == cached)
    #expect(try await f.core.loadTask(id: f.task.id) == f.task)
    #expect(try await diagnostics(f.core) == logs)
    #expect(f.store.canBeginTaskMutation(id: nil))
  }

  @Test("Revocation after a suspended read releases the lease without dispatching a write")
  func suspendedReadRevocation() async throws {
    let f = try await fixture()
    let gate = AdmissionReadGate()
    f.stub.loadTaskOverride = f.task
    f.stub.loadTaskGate = { await gate.suspend() }
    let logs = try await diagnostics(f.core)
    let cached = try #require(f.store.resolveTask(f.task.id))
    let todayReads = f.stub.loadTodayCallCount
    var dispatched = false
    let operation = Task { @MainActor in
      await f.store.mutateTaskReturningTask(id: f.task.id, publication: .deferred) {
        let current = try await f.stub.loadTask(id: f.task.id)
        guard gate.isCurrent else {
          throw MobileStore.TaskMutationAdmissionError.revokedBeforeDispatch
        }
        dispatched = true
        return try await f.core.updateTask(
          TaskUpdateDraft(id: current.id, title: "A stale write must not reach storage"))
      }
    }

    await gate.waitForEntry()
    #expect(!f.store.canBeginTaskMutation(id: f.task.id))
    var duplicateDispatched = false
    #expect(
      !(await f.store.mutateTaskReturningTask(id: f.task.id) {
        duplicateDispatched = true
        return f.task
      }))
    #expect(!duplicateDispatched)
    let settled = Task { @MainActor in
      await f.store.waitUntilTaskMutationsSettle()
      return true
    }

    // This models the caller's captured-scope decision. The VIZ owner separately
    // tests the actual account/window scope that supplies this decision.
    gate.isCurrent = false
    f.store.errorMessage = "The current surface owns this error"
    gate.release()

    #expect(!(await operation.value))
    #expect(await settled.value)
    #expect(!dispatched)
    #expect(f.store.errorMessage == "The current surface owns this error")
    #expect(f.stub.loadTodayCallCount == todayReads)
    #expect(f.store.resolveTask(f.task.id) == cached)
    #expect(try await f.core.loadTask(id: f.task.id) == f.task)
    #expect(try await diagnostics(f.core) == logs)
    #expect(f.store.canBeginTaskMutation(id: nil))
  }

  @Test("Ordinary errors still reach the existing error and diagnostics path", arguments: [false, true])
  func ordinaryErrorsRemainVisible(useCancellation: Bool) async throws {
    let f = try await fixture()
    let failure: any Error =
      useCancellation
      ? CancellationError()
      : NSError(domain: "MobileStoreMutationAdmissionTests", code: 7)
    let expected = UserFacingError.message(
      for: UserFacingError.classify(failure), copy: f.store.userFacingErrorCopy)

    #expect(
      !(await f.store.mutateTaskReturningTask(id: f.task.id) {
        throw failure
      }))

    #expect(f.store.errorMessage == expected)
    let logs = try await diagnostics(f.core)
    #expect(logs.contains { $0.origin == "ios.ui.action_failed" })
    #expect(try await f.core.loadTask(id: f.task.id) == f.task)
    #expect(f.store.canBeginTaskMutation(id: nil))
  }

  @Test("A committed write remains successful when its subsequent Today reload fails")
  func committedWriteKeepsItsReceipt() async throws {
    let f = try await fixture()
    f.stub.loadTodayError = .validation(field: "today", message: "Injected post-write read failure.")

    #expect(
      await f.store.mutateTaskReturningTask(id: f.task.id, publication: .deferred) {
        try await f.core.updateTask(TaskUpdateDraft(id: f.task.id, title: "Committed title"))
      })

    let saved = try await f.core.loadTask(id: f.task.id)
    #expect(saved.title == "Committed title")
    #expect(saved.notes == f.task.notes)
    #expect(f.store.resolveTask(f.task.id) == saved)
    #expect(f.store.canBeginTaskMutation(id: nil))
  }
}

/// A deterministic read suspension; no sleeps or wall-clock race expectations.
@MainActor
private final class AdmissionReadGate {
  var isCurrent = true
  private var entered = false
  private var entryWaiter: CheckedContinuation<Void, Never>?
  private var releaseWaiter: CheckedContinuation<Void, Never>?

  func suspend() async {
    entered = true
    entryWaiter?.resume()
    entryWaiter = nil
    await withCheckedContinuation { releaseWaiter = $0 }
  }

  func waitForEntry() async {
    if entered { return }
    await withCheckedContinuation { entryWaiter = $0 }
  }

  func release() {
    releaseWaiter?.resume()
    releaseWaiter = nil
  }
}
