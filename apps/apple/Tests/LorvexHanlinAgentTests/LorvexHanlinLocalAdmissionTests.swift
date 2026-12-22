import Foundation
import GRDB
import HanlinAgentCore
import HanlinHostContracts
import HanlinPlatformContracts
import Synchronization
import Testing
@testable import LorvexCore
@testable import LorvexHanlinAgent

/// Original Host/Dispatcher calls over original SQLite Core services.
/// Statement-trace rendezvous controls lookup completion without replacing the engine.
@MainActor
struct LorvexHanlinLocalAdmissionTests {
  @Test func dispatcherInvalidationDuringApprovedDependencyLookupDoesNotWrite() async throws {
    let fixture = try await LorvexLocalHostDatabaseFixture()
    defer { fixture.close() }
    let host = fixture.makeHost()
    let dispatcher = HanlinHostDispatcher(host: host)
    let catalog = try await host.catalog(for: fixture.contextA)
    let before = try fixture.databaseState()
    let arguments = try fixture.dependencyArguments()
    fixture.gate.arm(.nextTaskRead)
    let operation = _Concurrency.Task { @MainActor () -> Result<HanlinHostExecutionResult, Error> in
      do {
        return .success(
          try await dispatcher.dispatch(
            alias: "add_task_dependency", argumentsJSON: arguments,
            providerCallID: "local-cancel", runID: UUID(), step: 0,
            session: fixture.session, catalog: catalog, limits: .init()))
      } catch { return .failure(error) }
    }
    defer { fixture.gate.release(); operation.cancel() }
    try await fixture.gate.waitUntilHeld()
    #expect(fixture.approvals.count == 1, "The original Host already completed consent")
    await dispatcher.invalidate(fixture.session)
    #expect(!operation.isCancelled, "Exercise SDK -> host.cancel, not Swift Task cancellation")
    fixture.gate.release()
    switch await operation.value {
    case .success:
      Issue.record("The original SDK must suppress delivery to its revoked session")
    case .failure(let error):
      #expect(error as? HanlinHostError == .staleContext)
    }
    #expect(!operation.isCancelled)
    #expect(!fixture.gate.timedOut)
    #expect(fixture.gate.writeCount == 0, "Stop before the original Core mutation")
    #expect(
      try fixture.databaseState() == before,
      "Rows, dependencies, outbox, audit and local sequence must remain unchanged")
    #expect(fixture.refreshes.count == 0)
    let receipts = await dispatcher.receipts(for: fixture.session)
    #expect(receipts.count == 1)
    #expect(
      receipts.first?.effectState == .notDispatched,
      "The SDK keeps the correlated original-context result before suppressing delivery")
  }

  @Test func contextABACannotReviveLookupButCurrentHostReplayCommitsOnce() async throws {
    let fixture = try await LorvexLocalHostDatabaseFixture()
    defer { fixture.close() }
    let host = fixture.makeHost()
    let arguments = try fixture.dependencyArguments()
    let original = try await fixture.invocation(
      host: host, alias: "add_task_dependency", arguments: arguments)
    let before = try fixture.databaseState()
    fixture.gate.arm(.nextTaskRead)
    let operation = _Concurrency.Task { try await host.execute(original, progress: { _ in }) }
    defer { fixture.gate.release(); operation.cancel() }
    try await fixture.gate.waitUntilHeld()
    #expect(fixture.approvals.count == 1)
    await host.setContext(fixture.contextB)
    await host.setContext(fixture.contextA)
    #expect(!operation.isCancelled)
    fixture.gate.release()
    let refused = try await operation.value
    #expect(refused.effectState == .notDispatched)
    #expect(refused.context == fixture.contextA)
    #expect(fixture.gate.writeCount == 0)
    #expect(!fixture.gate.timedOut)
    #expect(try fixture.databaseState() == before)
    #expect(fixture.refreshes.count == 0)

    let current = try await fixture.invocation(
      host: host, alias: "add_task_dependency", arguments: arguments)
    let accepted = try await host.execute(current, progress: { _ in })
    #expect(accepted.effectState == .confirmedCommitted)
    let persisted = try await fixture.reader.loadTask(id: fixture.dependent.id)
    #expect(persisted.dependsOn == [fixture.prerequisite.id])
    #expect(persisted.title == fixture.dependent.title)
    #expect(persisted.notes == fixture.dependent.notes)
    let committed = try fixture.databaseState()
    #expect(committed != before)
    #expect(committed.outbox != before.outbox, "The original outbox coalesces unsynced entities")
    let dependencyEnvelope = try fixture.upsert(
      in: committed, entityType: "task_dependency",
      entityID: "\(fixture.dependent.id):\(fixture.prerequisite.id)")
    let storedEdge = try #require(committed.dependencies.first)
    let edgeVersion: String = storedEdge["version"]
    let envelopeVersion: String = dependencyEnvelope.row["version"]
    #expect(dependencyEnvelope.payload["task_id"] as? String == fixture.dependent.id)
    #expect(dependencyEnvelope.payload["depends_on_task_id"] as? String == fixture.prerequisite.id)
    #expect(dependencyEnvelope.payload["version"] as? String == edgeVersion)
    #expect(envelopeVersion == edgeVersion)
    #expect(committed.audit.count > before.audit.count)
    #expect(committed.localSequence == before.localSequence + 1)
    #expect(fixture.refreshes.count == 1)
    let writes = fixture.gate.writeCount
    let approvals = fixture.approvals.count
    // Re-enter Host.execute directly: this does not use the SDK dispatcher's replay cache.
    let replay = try await host.execute(current, progress: { _ in })
    #expect(replay == accepted)
    #expect(fixture.approvals.count == approvals)
    #expect(fixture.gate.writeCount == writes)
    #expect(fixture.refreshes.count == 1)
    #expect(try fixture.databaseState() == committed)

    let catalog = try await host.catalog(for: fixture.contextA)
    let wrongContext = try fixture.invocation(
      catalog: catalog, alias: "add_task_dependency", arguments: arguments,
      id: current.request.id,
      session: .init(conversationID: UUID(), context: fixture.contextB))
    let wrongReplay = try await host.execute(wrongContext, progress: { _ in })
    #expect(wrongReplay.effectState == .notDispatched)
    #expect(wrongReplay.context == fixture.contextB)
    #expect(wrongReplay != accepted, "An invocation ID does not grant another context a cached receipt")
    #expect(fixture.approvals.count == approvals)
    #expect(fixture.gate.writeCount == writes)

    await host.cancel(current.request.id)
    let committedAfterCancel = try await host.execute(current, progress: { _ in })
    #expect(
      committedAfterCancel == accepted,
      "Later cancellation cannot relabel a truthful same-context committed receipt")
    #expect(fixture.approvals.count == approvals)
    #expect(fixture.gate.writeCount == writes)
    #expect(fixture.refreshes.count == 1)
    #expect(try fixture.databaseState() == committed)
  }

  @Test func lateSuccessfulAndFailedReadsCannotRefillResetReceiptCache() async throws {
    for taskExists in [true, false] {
      let fixture = try await LorvexLocalHostDatabaseFixture()
      defer { fixture.close() }
      let host = fixture.makeHost()
      let arguments = try fixture.arguments([
        "id": taskExists ? fixture.dependent.id : UUID().uuidString.lowercased()
      ])
      let invocation = try await fixture.invocation(
        host: host, alias: "get_task", arguments: arguments)
      let before = try fixture.databaseState()
      fixture.gate.arm(.nextTaskRead)
      let operation = _Concurrency.Task { try await host.execute(invocation, progress: { _ in }) }
      defer { fixture.gate.release(); operation.cancel() }
      try await fixture.gate.waitUntilHeld()
      await host.setContext(fixture.contextB)
      fixture.gate.release()
      let late = try await operation.value
      #expect(late.context == fixture.contextA)
      #expect(late.effectState == .confirmedNoEffect)
      switch late.result.outcome {
      case .completed:
        #expect(taskExists)
      case .failed:
        #expect(!taskExists)
      default:
        Issue.record("The original lookup must complete or fail")
      }
      #expect(!fixture.gate.timedOut)
      let reads = fixture.gate.readCount
      let repeated = try await host.execute(invocation, progress: { _ in })
      #expect(repeated.effectState == .notDispatched)
      #expect(
        fixture.gate.readCount == reads,
        "An old-context invocation is refused before another read")
      #expect(fixture.gate.writeCount == 0)
      #expect(fixture.approvals.count == 0)
      #expect(fixture.refreshes.count == 0)

      // A context check alone cannot hide an old epoch refilling the cache from this probe.
      let currentCatalog = try await host.catalog(for: fixture.contextB)
      let currentRequest = try fixture.invocation(
        catalog: currentCatalog, alias: "get_task",
        arguments: try fixture.arguments(["id": fixture.dependent.id]),
        id: invocation.request.id,
        session: .init(conversationID: UUID(), context: fixture.contextB))
      let currentResult = try await host.execute(currentRequest, progress: { _ in })
      #expect(currentResult.context == fixture.contextB)
      #expect(currentResult.effectState == .confirmedNoEffect)
      if case .completed = currentResult.result.outcome {
      } else {
        Issue.record("The current context must perform its valid original read")
      }
      #expect(
        fixture.gate.readCount > reads,
        "A current-context invocation must read instead of finding an old epoch's receipt")
      #expect(try fixture.databaseState() == before)
    }
  }

  @Test func postcommitResetPreservesSDKReceiptPersistedStateAndOneRefresh() async throws {
    let fixture = try await LorvexLocalHostDatabaseFixture()
    defer { fixture.close() }
    let host = fixture.makeHost()
    let dispatcher = HanlinHostDispatcher(host: host)
    let catalog = try await host.catalog(for: fixture.contextA)
    let run = UUID()
    let providerCallID = "postcommit-reset"
    let arguments = try fixture.arguments(["id": fixture.dependent.id])
    let before = try fixture.databaseState()
    fixture.gate.arm(.taskReadAfterCommit)
    let operation = _Concurrency.Task { @MainActor () -> Result<HanlinHostExecutionResult, Error> in
      do {
        return .success(
          try await dispatcher.dispatch(
            alias: "complete_task", argumentsJSON: arguments,
            providerCallID: providerCallID, runID: run, step: 0,
            session: fixture.session, catalog: catalog, limits: .init()))
      } catch { return .failure(error) }
    }
    defer { fixture.gate.release(); operation.cancel() }
    try await fixture.gate.waitUntilHeld()
    #expect(fixture.gate.observedTaskCommit)
    #expect(fixture.gate.writeCount > 0)
    #expect(fixture.refreshes.count == 0, "The final original task lookup is still held")
    // This second original Core connection was opened before the gate was armed.
    // Real persisted state, not the trace COMMIT callback, proves the commit.
    let committedBeforeReset = try fixture.databaseState()
    let rowBeforeReset = try await fixture.reader.loadTask(id: fixture.dependent.id)
    #expect(rowBeforeReset.status == .completed)
    #expect(committedBeforeReset.taskRows != before.taskRows)
    #expect(
      committedBeforeReset.outbox != before.outbox,
      "A coalesced replacement can keep the same number of queued envelopes")
    let taskEnvelope = try fixture.upsert(
      in: committedBeforeReset, entityType: "task", entityID: fixture.dependent.id)
    let storedTask = try #require(
      committedBeforeReset.taskRows.first { row in
        let id: String = row["id"]
        return id == fixture.dependent.id
      })
    let storedVersion: String = storedTask["version"]
    let envelopeVersion: String = taskEnvelope.row["version"]
    #expect(taskEnvelope.payload["id"] as? String == fixture.dependent.id)
    #expect(taskEnvelope.payload["status"] as? String == "completed")
    #expect(taskEnvelope.payload["version"] as? String == storedVersion)
    #expect(envelopeVersion == storedVersion)
    #expect(committedBeforeReset.audit.count > before.audit.count)
    #expect(committedBeforeReset.localSequence == before.localSequence + 1)
    await host.setContext(fixture.contextB)
    #expect(!operation.isCancelled)
    fixture.gate.release()
    switch await operation.value {
    case .success:
      Issue.record("The original SDK must suppress delivery after the context reset")
    case .failure(let error):
      #expect(error as? HanlinHostError == .staleContext)
    }
    #expect(!fixture.gate.timedOut)
    let receipts = await dispatcher.receipts(for: fixture.session)
    let receipt = try #require(receipts.first)
    #expect(receipts.count == 1)
    #expect(
      receipt.effectState == .confirmedCommitted,
      "A later context reset cannot relabel an original committed write")
    #expect(receipt.context == fixture.contextA)
    #expect(receipt.reconciliationReference == receipt.result.invocationID.rawValue)
    #expect(try fixture.databaseState() == committedBeforeReset)
    #expect(fixture.refreshes.count == 1, "The original post-write refresh still runs exactly once")

    let oldRequest = try fixture.invocation(
      catalog: catalog, alias: "complete_task", arguments: arguments,
      id: receipt.result.invocationID, run: run, providerCallID: providerCallID)
    let repeated = try await host.execute(oldRequest, progress: { _ in })
    #expect(repeated.effectState == .notDispatched)
    #expect(try fixture.databaseState() == committedBeforeReset)
    #expect(fixture.refreshes.count == 1)
  }
}

@MainActor
private final class LorvexLocalHostDatabaseFixture {
  let gate = LorvexLocalHostSQLGate()
  let approvals = LorvexLocalHostCounter()
  let refreshes = LorvexLocalHostCounter()
  let core: SwiftLorvexCoreService
  let reader: SwiftLorvexCoreService
  let dependent: LorvexTask
  let prerequisite: LorvexTask
  let contextA: HanlinHostContext
  let contextB: HanlinHostContext
  let session: HanlinHostSession
  private let directory: URL

  init() async throws {
    directory = FileManager.default.temporaryDirectory
      .appending(path: "LorvexLocalHostAdmission-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let path = directory.appending(path: "tasks.sqlite").path
    core = SwiftLorvexCoreService(databasePath: path, writeInitiatorDefault: "user")
    prerequisite = try await core.createTask(.init(title: "Original prerequisite"))
    dependent = try await core.createTask(
      .init(
        title: "Original dependent", notes: "Preserved local context"))
    // Open and migrate both original connections before any rendezvous can hold the writer.
    reader = SwiftLorvexCoreService(databasePath: path, writeInitiatorDefault: "user")
    _ = try reader.store()
    _ = try await reader.loadTask(id: dependent.id)
    let namespaceA = try HanlinConversationNamespace(
      app: "lorvex", account: "local-fixture-a", workspace: "personal", space: "tasks")
    let namespaceB = try HanlinConversationNamespace(
      app: "lorvex", account: "local-fixture-b", workspace: "personal", space: "tasks")
    contextA = .init(namespace: namespaceA, sceneID: UUID(), generation: UUID())
    contextB = .init(namespace: namespaceB, sceneID: UUID(), generation: UUID())
    session = .init(conversationID: UUID(), context: contextA)
    let traceGate = gate
    try await core.store().writer.writeWithoutTransaction { db in
      db.trace(options: .statement) { traceGate.visit($0) }
    }
  }

  func makeHost() -> LorvexHanlinHost {
    let approvals = approvals
    let refreshes = refreshes
    return LorvexHanlinHost(
      core: core, context: contextA,
      authorizeWrite: { _ in
        approvals.increment(); return true
      },
      didWrite: { refreshes.increment() })
  }

  func arguments(_ value: [String: String]) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
  }

  func dependencyArguments() throws -> String {
    try arguments(["dependent_id": dependent.id, "prerequisite_id": prerequisite.id])
  }

  func databaseState() throws -> LorvexLocalDatabaseState {
    try reader.read { db in
      LorvexLocalDatabaseState(
        taskRows: try Row.fetchAll(db, sql: "SELECT * FROM tasks ORDER BY id"),
        dependencies: try Row.fetchAll(db, sql: "SELECT * FROM task_dependencies ORDER BY task_id, depends_on_task_id"),
        outbox: try Row.fetchAll(db, sql: "SELECT * FROM sync_outbox ORDER BY id"),
        audit: try Row.fetchAll(db, sql: "SELECT * FROM ai_changelog ORDER BY id"),
        localSequence: try Int64.fetchOne(
          db, sql: "SELECT value FROM local_counters WHERE name = 'local_change_seq'") ?? -1)
    }
  }

  func upsert(
    in snapshot: LorvexLocalDatabaseState, entityType: String, entityID: String
  ) throws -> (row: Row, payload: [String: Any]) {
    let matches = snapshot.outbox.filter { row in
      let type: String = row["entity_type"]
      let id: String = row["entity_id"]
      let operation: String = row["operation"]
      return type == entityType && id == entityID && operation == "upsert"
    }
    #expect(matches.count == 1, "The original queue coalesces this fixture's pending upsert")
    let row = try #require(matches.first)
    let payloadText: String = row["payload"]
    let payload = try #require(
      JSONSerialization.jsonObject(with: Data(payloadText.utf8)) as? [String: Any])
    return (row, payload)
  }

  func invocation(
    host: LorvexHanlinHost, alias: String, arguments: String
  ) async throws -> HanlinHostInvocation {
    let catalog = try await host.catalog(for: contextA)
    return try invocation(catalog: catalog, alias: alias, arguments: arguments)
  }

  func invocation(
    catalog: HanlinHostCatalog, alias: String, arguments: String,
    id: HanlinToolInvocationID? = nil, run: UUID = UUID(),
    providerCallID: String = UUID().uuidString,
    session overrideSession: HanlinHostSession? = nil
  ) throws -> HanlinHostInvocation {
    let tool = try #require(catalog.tools.first { $0.route.alias == alias })
    let invocationID = try id ?? HanlinToolInvocationID(validating: UUID().uuidString.lowercased())
    let bytes = Data(arguments.utf8)
    let request = HanlinToolInvocationRequest(
      id: invocationID, logicalToolID: tool.route.logicalToolID, aliasUsed: alias,
      descriptorRevision: tool.route.descriptorRevision, routingTableRevision: catalog.revision,
      arguments: try HanlinJSONValue.decodeCanonicalJSON(bytes), origin: .assistantModel,
      idempotencyKey: invocationID.rawValue, deadline: Date().addingTimeInterval(30), limits: try .init())
    return .init(
      request: request, session: overrideSession ?? session, runID: run, step: 0,
      providerCallID: providerCallID, writeGuarantee: tool.writeGuarantee,
      originalArgumentsJSON: bytes)
  }

  func close() {
    gate.release()
    try? core.store().writer.close()
    try? reader.store().writer.close()
    try? FileManager.default.removeItem(at: directory)
  }
}

private struct LorvexLocalDatabaseState: Equatable {
  let taskRows: [Row]
  let dependencies: [Row]
  let outbox: [Row]
  let audit: [Row]
  let localSequence: Int64
}

private final class LorvexLocalHostCounter: Sendable {
  private let value = Mutex(0)
  var count: Int { value.withLock { $0 } }
  func increment() { value.withLock { $0 += 1 } }
}

/// Only the owned fixture queue is suspended. Deadlines bound fixture failures;
/// all ordering comes from the original SQLite statement rendezvous.
private final class LorvexLocalHostSQLGate: Sendable {
  enum Mode: Sendable, Equatable { case nextTaskRead, taskReadAfterCommit }
  private enum FixtureError: Error { case lookupCheckpointNotReached }
  private struct State {
    var enabled = false
    var mode = Mode.nextTaskRead
    var holdNextRead = false
    var sawTaskWrite = false
    var observedTaskCommit = false
    var didHold = false
    var timedOut = false
    var reads = 0
    var writes = 0
    var waiter: CheckedContinuation<Void, Error>?
  }
  private let state = Mutex(State())
  private let signal = DispatchSemaphore(value: 0)
  var readCount: Int { state.withLock { $0.reads } }
  var writeCount: Int { state.withLock { $0.writes } }
  var timedOut: Bool { state.withLock { $0.timedOut } }
  var observedTaskCommit: Bool { state.withLock { $0.observedTaskCommit } }

  func arm(_ mode: Mode) {
    state.withLock { value in
      precondition(value.waiter == nil)
      value = State(enabled: true, mode: mode, holdNextRead: mode == .nextTaskRead)
    }
  }

  func waitUntilHeld() async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      let reached = state.withLock { value -> Bool in
        if value.didHold { return true }
        precondition(value.waiter == nil)
        value.waiter = continuation
        return false
      }
      if reached { continuation.resume(); return }
      DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [self] in
        let pending = state.withLock { value in
          let pending = value.waiter
          value.waiter = nil
          return pending
        }
        pending?.resume(throwing: FixtureError.lookupCheckpointNotReached)
      }
    }
  }

  func release() { signal.signal() }

  func visit(_ event: Database.TraceEvent) {
    guard case .statement(let statement) = event else { return }
    let sql = statement.sql.uppercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    let checkpoint = state.withLock { value -> (Bool, CheckedContinuation<Void, Error>?) in
      guard value.enabled else { return (false, nil) }
      if sql.hasPrefix("INSERT") || sql.hasPrefix("UPDATE") || sql.hasPrefix("DELETE") {
        value.writes += 1
      }
      if sql.hasPrefix("UPDATE TASKS ") || sql.hasPrefix("UPDATE \"TASKS\" ") {
        value.sawTaskWrite = true
      }
      if value.mode == .taskReadAfterCommit, value.sawTaskWrite, sql.hasPrefix("COMMIT") {
        value.observedTaskCommit = true
        value.holdNextRead = !value.didHold
      }
      guard sql.hasPrefix("SELECT"), sql.contains("FROM TASKS WHERE ID = ?") else {
        return (false, nil)
      }
      value.reads += 1
      guard value.holdNextRead, !value.didHold else { return (false, nil) }
      value.holdNextRead = false
      value.didHold = true
      let pending = value.waiter
      value.waiter = nil
      return (true, pending)
    }
    if checkpoint.0 {
      checkpoint.1?.resume()
      let result = signal.wait(timeout: .now() + 10)
      state.withLock { $0.timedOut = result == .timedOut }
    }
  }
}
