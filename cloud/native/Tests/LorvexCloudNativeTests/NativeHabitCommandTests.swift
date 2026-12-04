import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexWorkflow
import XCTest
import LorvexCloudNativeCore

/// Exercises the original shared Swift command and its existing helper boundary.
/// Actual app-service parity is a separate original-product/candidate gate.
public final class NativeHabitCommandTests: XCTestCase {
  private let habitId = "019ad4b2-0000-7000-8000-000000000081"
  private let otherTaskId = "019ad4b2-0000-7000-8000-000000000082"
  private let day = "2026-12-04"
  private let otherDay = "2026-12-03"
  private let now = "2026-12-04T12:00:00.000Z"
  private let created = "2026-12-01T08:00:00.000Z"
  private let note = "שָׁלוֹם محفوظ 中文 😀 e\u{0301}"
  private let fixtureDevice = "native-habit-fixture"

  private struct Fixture {
    let store: LorvexStore
    let clock: NativeClock
    var session: HlcSession { HlcSession(handle: clock) }
  }

  private func fixture(
    value: Int? = 2, target: Int = 3, skips: Bool = true,
    archived: Bool = false, tasks: Bool = false,
    frequency: String = "daily", milestone: Int? = nil,
    completionVersion: String? = nil
  ) throws -> Fixture {
    let store = try Bootstrap.store()
    let clock = try NativeClock(deviceId: fixtureDevice,
      date: Date(timeIntervalSince1970: 1_796_300_000))
    let fixture = Fixture(store: store, clock: clock)
    try store.writer.write { db in
      let session = fixture.session
      try SyncCheckpoints.set(db, key: SyncCheckpoints.keyDeviceId, value: fixtureDevice)
      try PreferenceRepo.setPreference(db, key: PreferenceKeys.prefTimezone,
        value: "\"UTC\"", version: session.nextVersionString(), now: created)
      try db.execute(sql: """
        INSERT INTO habits
          (id, name, frequency_type, per_period_target, target_count, milestone_target,
           archived, version, created_at, updated_at, position)
        VALUES (?, ?, ?, 3, ?, ?, ?, ?, ?, ?, 0)
        """, arguments: [habitId, "הרגל محفوظ 中文 😀", frequency, target, milestone,
          archived ? 1 : 0, session.nextVersionString(), created, created])
      if let value {
        try db.execute(sql: """
          INSERT INTO habit_completions
            (habit_id, completed_date, value, note, version, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?)
          """, arguments: [habitId, day, value, note,
            completionVersion ?? session.nextVersionString(), created, created])
      }
      if skips {
        for date in [day, otherDay] {
          try db.execute(sql: """
            INSERT INTO habit_skips
              (habit_id, skipped_date, version, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?)
            """, arguments: [habitId, date, session.nextVersionString(), created, created])
        }
      }
      if tasks {
        // Sharing a textual UUID across entity kinds does not make a task a
        // dependency of the habit; the second task is independently unrelated.
        for id in [habitId, otherTaskId] {
          _ = try TaskCreate.createTask(db, hlc: session,
            input: CreateTaskInput(id: id, task: .init(title: "משימה " + id)))
        }
      }
    }
    return fixture
  }

  private func snapshot(_ fixture: Fixture) throws -> [SyncEnvelope] {
    try fixture.store.writer.write { db in
      let report = try Outbox.enqueueAllLiveForFullResync(db)
      XCTAssertEqual(report.skipped, 0)
      return try Outbox.getPending(db).map(\.envelope)
    }
  }

  private func request(
    _ envelopes: [SyncEnvelope], action: String = "complete_habit",
    id: String? = nil, date: String? = "2026-12-04",
    contract: String? = "habit_completion_v1",
    scope: String? = nil, versions: [String]? = nil
  ) -> NativeRequest {
    .init(envelopes: envelopes, action: action,
      arguments: .init(id: id ?? habitId, date: date),
      now: now, timezone: "UTC", snapshotScope: scope,
      observedVersions: versions, commandContract: contract)
  }

  private func object(_ envelope: SyncEnvelope) throws -> [String: JSONValue] {
    guard case .object(let value)? = JSONValue.parse(envelope.payload) else {
      throw NativeError.invalidRequest("test fixture payload")
    }
    return value
  }

  private func wire<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(value)
  }

  private func rawRequest(
    _ request: NativeRequest, change: (inout [String: Any]) -> Void
  ) throws -> Data {
    var raw = try XCTUnwrap(JSONSerialization.jsonObject(
      with: wire(request)) as? [String: Any])
    change(&raw)
    return try JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys])
  }

  private func currentCompletion(_ fixture: Fixture) throws -> JSONValue? {
    try fixture.store.writer.read {
      try PayloadLoaders.loadHabitCompletionSyncPayload(
        $0, habitId: habitId, completedDate: day)
    }
  }

  public func testPartialCompletionPreservesMetadataAndDeletesOnlyItsDaySkip() throws {
    let baseline = try snapshot(fixture())
    let priorSkip = try XCTUnwrap(baseline.first {
      $0.entityType == .habitSkip && $0.entityId == habitId + ":" + day
    })
    let result = try NativeExecutor.executeHabit(request(baseline))
    XCTAssertTrue(result.changed)
    XCTAssertEqual(result.commandContract, "habit_completion_v1")
    XCTAssertEqual(result.result.habitId, habitId)
    XCTAssertEqual(result.result.date, day)
    let completion = try XCTUnwrap(result.envelopes.first { $0.entityType == .habitCompletion })
    let payload = try object(completion)
    XCTAssertEqual(payload["value"], .int(3))
    XCTAssertEqual(payload["note"], .string(note))
    if case .string(let preserved)? = payload["note"] {
      XCTAssertEqual(Array(preserved.utf8), Array(note.utf8))
    } else { XCTFail("authored note missing") }
    XCTAssertEqual(payload["created_at"], .string(created))
    XCTAssertEqual(payload["updated_at"], .string(now))
    XCTAssertEqual(payload["version"], .string(completion.version.description))
    let skip = try XCTUnwrap(result.envelopes.first { $0.entityType == .habitSkip })
    XCTAssertEqual(skip.operation, .delete)
    XCTAssertEqual(skip.entityId, habitId + ":" + day)
    XCTAssertEqual(JSONValue.parse(skip.payload), JSONValue.parse(priorSkip.payload))
    XCTAssertGreaterThan(skip.version, priorSkip.version)
    XCTAssertFalse(result.envelopes.contains { $0.entityId == habitId + ":" + otherDay })
    XCTAssertEqual(result.envelopes.count, 2)
    for envelope in result.envelopes {
      XCTAssertTrue(try SyncPayloadTransportValidation.violations(for: envelope).isEmpty)
    }
  }

  public func testAtTargetNoopKeepsSkipButAboveTargetUsesOriginalNormalization() throws {
    let atTarget = try NativeExecutor.executeHabit(request(snapshot(fixture(value: 3))))
    XCTAssertFalse(atTarget.changed)
    XCTAssertTrue(atTarget.envelopes.isEmpty)
    let aboveTarget = try NativeExecutor.executeHabit(request(snapshot(fixture(value: 5))))
    let completion = try XCTUnwrap(aboveTarget.envelopes.first { $0.entityType == .habitCompletion })
    XCTAssertEqual(try object(completion)["value"], .int(3))
    XCTAssertEqual(try object(completion)["note"], .string(note))
    XCTAssertEqual(try object(completion)["created_at"], .string(created))
    XCTAssertTrue(aboveTarget.envelopes.contains {
      $0.entityType == .habitSkip && $0.operation == .delete
    })
  }

  public func testWholeDayUncompleteRetainsFullPriorPayloadAndDoesNotDeleteSkip() throws {
    let baseline = try snapshot(fixture())
    let prior = try XCTUnwrap(baseline.first { $0.entityType == .habitCompletion })
    let result = try NativeExecutor.executeHabit(request(baseline, action: "uncomplete_habit"))
    XCTAssertTrue(result.changed)
    XCTAssertEqual(result.envelopes.count, 1)
    let deleted = try XCTUnwrap(result.envelopes.first)
    XCTAssertEqual(deleted.entityType, .habitCompletion)
    XCTAssertEqual(deleted.operation, .delete)
    XCTAssertEqual(JSONValue.parse(deleted.payload), JSONValue.parse(prior.payload))
    XCTAssertGreaterThan(deleted.version, prior.version)
    XCTAssertEqual(try object(deleted)["version"], .string(prior.version.description))

    let absent = try NativeExecutor.executeHabit(request(
      snapshot(fixture(value: nil)), action: "uncomplete_habit"))
    XCTAssertFalse(absent.changed)
    XCTAssertTrue(absent.envelopes.isEmpty)
  }

  public func testOriginalDateActiveHabitAndContractGuardsRemainRequired() throws {
    let baseline = try snapshot(fixture())
    for date in [nil, "2026-2-04", "2026-02-30", "0000-01-01"] as [String?] {
      XCTAssertThrowsError(try NativeExecutor.executeHabit(request(baseline, date: date)))
    }
    for contract in [nil, "", "habit_completion_v2"] as [String?] {
      XCTAssertThrowsError(try NativeExecutor.executeHabit(request(baseline, contract: contract)))
    }
    XCTAssertThrowsError(try NativeExecutor.executeHabit(request(baseline, action: "start_task")))
    XCTAssertThrowsError(try NativeExecutor.executeHabit(request(baseline, id: otherTaskId))) {
      XCTAssertEqual($0 as? HabitCompletionError, .habitNotFound(self.otherTaskId))
    }
    let archived = try snapshot(fixture(archived: true))
    for action in ["complete_habit", "uncomplete_habit"] {
      XCTAssertThrowsError(try NativeExecutor.executeHabit(request(archived, action: action))) {
        XCTAssertEqual($0 as? HabitCompletionError, .archivedHabit("הרגל محفوظ 中文 😀"))
      }
    }
  }

  public func testOriginalStreakAndCountMilestoneOutcomesStayInSwift() throws {
    let streak = try fixture(value: nil, target: 1, skips: false, milestone: 3)
    for (index, date) in ["2026-12-02", "2026-12-03", day].enumerated() {
      let outcome = try streak.store.writer.write {
        try HabitCompletionCommand(action: .complete, habitId: habitId, date: date)
          .execute($0, hlc: streak.session, deviceId: fixtureDevice, timestamp: { now })
      }
      XCTAssertTrue(outcome.changed)
      XCTAssertEqual(outcome.justReached, index == 2 ? 3 : nil)
    }
    let count = try fixture(value: nil, target: 1, skips: false,
      frequency: "times_per_week", milestone: 2)
    for (index, date) in [otherDay, day].enumerated() {
      let outcome = try count.store.writer.write {
        try HabitCompletionCommand(action: .complete, habitId: habitId, date: date)
          .execute($0, hlc: count.session, deviceId: fixtureDevice, timestamp: { now })
      }
      XCTAssertEqual(outcome.justReached, index == 1 ? 2 : nil)
    }
  }

  public func testLateSkipDeleteFailureRollsBackCompletionOutboxAndTombstone() throws {
    let fixture = try fixture()
    let before = try currentCompletion(fixture)
    let beforeSkip = try fixture.store.writer.read {
      try PayloadLoaders.loadHabitSkipSyncPayload($0, habitId: habitId, skippedDate: day)
    }
    let beforeOutbox = try fixture.store.writer.read {
      try Int.fetchOne($0, sql: "SELECT count(*) FROM sync_outbox")
    }
    try fixture.store.writer.write {
      try $0.execute(sql: """
        CREATE TRIGGER native_habit_skip_failure BEFORE DELETE ON habit_skips
        BEGIN SELECT RAISE(ABORT, 'synthetic_habit_skip_failure'); END
        """)
    }
    XCTAssertThrowsError(try fixture.store.writer.write {
      try HabitCompletionCommand(action: .complete, habitId: habitId, date: day)
        .execute($0, hlc: fixture.session, deviceId: fixtureDevice, timestamp: { now })
    }) { XCTAssertTrue(String(describing: $0).contains("synthetic_habit_skip_failure")) }
    XCTAssertEqual(try currentCompletion(fixture), before)
    XCTAssertEqual(try fixture.store.writer.read {
      try PayloadLoaders.loadHabitSkipSyncPayload($0, habitId: habitId, skippedDate: day)
    }, beforeSkip)
    XCTAssertEqual(try fixture.store.writer.read {
      try Int.fetchOne($0, sql: "SELECT count(*) FROM sync_outbox")
    }, beforeOutbox)
    XCTAssertEqual(try fixture.store.writer.read {
      try Int.fetchOne($0, sql: "SELECT count(*) FROM sync_tombstones")
    }, 0)
    // Reuse the same mutable clock after rollback, as original callers do.
    // SQL atomicity is not a claim that this in-memory clock rewinds.
    try fixture.store.writer.write { try $0.execute(sql: "DROP TRIGGER native_habit_skip_failure") }
    let recovered = try fixture.store.writer.write {
      try HabitCompletionCommand(action: .complete, habitId: habitId, date: day)
        .execute($0, hlc: fixture.session, deviceId: fixtureDevice, timestamp: { now })
    }
    XCTAssertTrue(recovered.changed)
    let stored = try XCTUnwrap(try currentCompletion(fixture))
    guard case .object(let payload) = stored else { return XCTFail("completion missing") }
    XCTAssertEqual(payload["value"], .int(3))
  }

  public func testHabitResultAcknowledgesExecutedNormalizedIdentityAndDate() throws {
    let baseline = try snapshot(fixture())
    let result = try NativeExecutor.executeHabit(request(baseline, id: " \n" + habitId + "\t "))
    XCTAssertEqual(result.result.habitId, habitId)
    XCTAssertEqual(result.result.date, day)
    let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: wire(result)) as? [String: Any])
    XCTAssertEqual(raw["command_contract"] as? String, "habit_completion_v1")
    let body = try XCTUnwrap(raw["result"] as? [String: Any])
    XCTAssertEqual(Set(body.keys), Set(["habit_id", "date"]))
    XCTAssertNil(raw["snapshot_scope"])
    XCTAssertThrowsError(try NativeExecutor.executeHabit(request(baseline, id: "not-a-uuid")))
  }

  public func testAdditiveMalformedWireFieldsKeepOldTaskDecodeButRefuseHabitExecution() throws {
    let baseline = try snapshot(fixture(tasks: true))
    let task = NativeRequest(envelopes: baseline, action: "start_task",
      arguments: .init(id: habitId), now: now, timezone: "UTC")
    let expected = try wire(NativeExecutor.execute(task))
    let values: [Any] = [17, ["unexpected": true], [1, 2], true, NSNull()]
    for value in values {
      let data = try rawRequest(task) {
        $0["command_contract"] = value
        var args = $0["arguments"] as! [String: Any]
        args["date"] = value
        $0["arguments"] = args
      }
      let decoded = try JSONDecoder().decode(NativeRequest.self, from: data)
      XCTAssertNil(decoded.commandContract)
      XCTAssertNil(decoded.arguments.date)
      XCTAssertEqual(try wire(NativeExecutor.execute(decoded)), expected)

      for field in ["command_contract", "date"] {
        let malformedHabit = try rawRequest(request(baseline)) {
          if field == "command_contract" { $0[field] = value }
          else {
            var args = $0["arguments"] as! [String: Any]
            args[field] = value
            $0["arguments"] = args
          }
        }
        let habit = try JSONDecoder().decode(NativeRequest.self, from: malformedHabit)
        XCTAssertThrowsError(try NativeExecutor.executeHabit(habit))
      }
    }
  }

  public func testEveryOriginalKnownWireFieldKeepsStrictDecoding() throws {
    let task = NativeRequest(envelopes: [], action: "start_task",
      arguments: .init(id: habitId), now: now, timezone: "UTC")
    let invalid: [(String, Any)] = [
      ("envelopes", 4), ("action", false), ("arguments", []),
      ("device_id", 8), ("now", [:]), ("timezone", 4),
      ("snapshot_scope", true), ("observed_versions", "invalid")
    ]
    for (key, value) in invalid {
      XCTAssertThrowsError(try JSONDecoder().decode(NativeRequest.self,
        from: rawRequest(task) { $0[key] = value }))
    }
    for key in ["id", "depends_on_id"] {
      XCTAssertThrowsError(try JSONDecoder().decode(NativeRequest.self,
        from: rawRequest(task) {
          var args = $0["arguments"] as! [String: Any]
          args[key] = 17
          $0["arguments"] = args
        }))
    }
    for key in ["envelopes", "action", "arguments", "device_id"] {
      XCTAssertThrowsError(try JSONDecoder().decode(NativeRequest.self,
        from: rawRequest(task) { $0.removeValue(forKey: key) }))
    }
  }

  public func testTaskAndHabitProjectionScopesCannotCrossEntryFamilies() throws {
    let baseline = try snapshot(fixture(tasks: true))
    let versions = baseline.map { $0.version.description }
    for scope in ["independent_tasks_v1", "independent_tasks_v2"] {
      let task = try NativeExecutor.execute(.init(envelopes: baseline, action: "start_task",
        arguments: .init(id: habitId), now: now, timezone: "UTC",
        snapshotScope: scope, observedVersions: versions))
      XCTAssertEqual(task.snapshotScope, scope)
      XCTAssertThrowsError(try NativeExecutor.executeHabit(request(
        baseline, scope: scope, versions: versions)))
    }
    XCTAssertThrowsError(try NativeExecutor.execute(.init(envelopes: baseline,
      action: "start_task", arguments: .init(id: habitId), now: now, timezone: "UTC",
      snapshotScope: "independent_tasks_for_habits_v1", observedVersions: versions)))
    for action in ["complete_habit", "uncomplete_habit"] {
      let habit = try NativeExecutor.executeHabit(request(baseline, action: action,
        scope: "independent_tasks_for_habits_v1", versions: versions))
      XCTAssertEqual(habit.commandContract, "habit_completion_v1")
      XCTAssertEqual(habit.snapshotScope, "independent_tasks_for_habits_v1")
      XCTAssertEqual(habit.result.habitId, habitId)
      XCTAssertEqual(habit.result.date, day)
    }
    XCTAssertThrowsError(try NativeExecutor.executeHabit(request(
      baseline, scope: "unknown", versions: versions)))
    XCTAssertThrowsError(try NativeExecutor.executeHabit(request(
      baseline, versions: versions)))
  }

  public func testHabitProjectedClockContextKeepsMultiplicityAndOriginalClockHolds() throws {
    let baseline = try snapshot(fixture())
    let versions = baseline.map { $0.version.description }
    for invalid in [nil, [], Array(versions.dropLast()),
      Array(repeating: versions[0], count: versions.count),
      versions + ["invalid"]] as [[String]?] {
      XCTAssertThrowsError(try NativeExecutor.executeHabit(request(baseline,
        scope: "independent_tasks_for_habits_v1", versions: invalid)))
    }
    let unsafe = [
      try Hlc(physicalMs: Hlc.maxOperationalWirePhysicalMs + 1, counter: 0,
        deviceSuffix: "abcdabcdabcdabcd"),
      try Hlc(physicalMs: Hlc.maxOperationalWirePhysicalMs, counter: Hlc.maxCounter,
        deviceSuffix: "abcdabcdabcdabcd")
    ]
    for clock in unsafe {
      XCTAssertNotNil(FutureRecordHold.clockDeferralReason(for: clock))
      XCTAssertThrowsError(try NativeExecutor.executeHabit(request(baseline,
        scope: "independent_tasks_for_habits_v1",
        versions: versions + [clock.description]))) {
        guard case NativeError.incompleteSnapshot(let text) = $0 else {
          return XCTFail("Unexpected unsafe clock error: \($0)")
        }
        XCTAssertEqual(text, "canonical invariant requires reconciliation")
      }
    }
  }

  public func testIndependentTaskOmissionKeepsExactHabitOutputAndAllClockContext() throws {
    let baseline = try snapshot(fixture(tasks: true))
    let selected = baseline.filter { $0.entityType != .task }
    XCTAssertEqual(baseline.count - selected.count, 2)
    for action in ["complete_habit", "uncomplete_habit"] {
      let full = try NativeExecutor.executeHabit(request(baseline, action: action))
      let projected = try NativeExecutor.executeHabit(request(selected, action: action,
        scope: "independent_tasks_for_habits_v1",
        versions: baseline.map { $0.version.description }))
      XCTAssertEqual(full.envelopes, projected.envelopes)
      XCTAssertEqual(full.changed, projected.changed)
      XCTAssertEqual(full.result.habitId, projected.result.habitId)
      XCTAssertEqual(full.result.date, projected.result.date)
      XCTAssertEqual(projected.snapshotScope, "independent_tasks_for_habits_v1")
      // This small actual native case proves the entry's scope semantics. The
      // Node selector closure and large-account acceptance remain separate gates.
    }
  }

  public func testRetainedMalformedFutureDuplicateAndMissingParentSnapshotsFailClosed() throws {
    let baseline = try snapshot(fixture())
    XCTAssertThrowsError(try NativeExecutor.executeHabit(request(baseline + [baseline[0]])))
    var malformed = baseline
    let index = try XCTUnwrap(malformed.firstIndex { $0.entityType == .habitCompletion })
    malformed[index].payload = "{}"
    XCTAssertThrowsError(try NativeExecutor.executeHabit(request(malformed)))
    var future = baseline
    let old = future[index]
    future[index] = SyncEnvelope(entityType: old.entityType, entityId: old.entityId,
      operation: old.operation, version: old.version,
      payloadSchemaVersion: LorvexVersion.payloadSchemaVersion + 1,
      payload: old.payload, deviceId: old.deviceId)
    XCTAssertThrowsError(try NativeExecutor.executeHabit(request(future)))
    XCTAssertThrowsError(try NativeExecutor.executeHabit(request(
      baseline.filter { $0.entityType != .habit })))
  }

  public func testFutureCompletionFloorDominatesWithoutDroppingAuthoredFields() throws {
    let floor = "9000000000000_0000_aaaaaaaaaaaaaaaa"
    let baseline = try snapshot(fixture(skips: false, completionVersion: floor))
    for action in ["complete_habit", "uncomplete_habit"] {
      let result = try NativeExecutor.executeHabit(request(baseline, action: action))
      let emitted = try XCTUnwrap(result.envelopes.first { $0.entityType == .habitCompletion })
      XCTAssertGreaterThan(emitted.version, try Hlc.parseCanonical(floor))
      XCTAssertEqual(try object(emitted)["note"], .string(note))
      XCTAssertEqual(try object(emitted)["created_at"], .string(created))
    }
  }

  public func testOriginalTaskRequestAndResponseStillOmitNewOptionalWireKeys() throws {
    let baseline = try snapshot(fixture(tasks: true))
    let request = NativeRequest(envelopes: baseline, action: "start_task",
      arguments: .init(id: habitId), now: now, timezone: "UTC")
    let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: wire(request)) as? [String: Any])
    XCTAssertEqual(Set(raw.keys), Set(["envelopes", "action", "arguments", "device_id", "now", "timezone"]))
    XCTAssertEqual(Set(try XCTUnwrap(raw["arguments"] as? [String: Any]).keys), Set(["id"]))
    let response = try NativeExecutor.execute(request)
    let output = try XCTUnwrap(JSONSerialization.jsonObject(with: wire(response)) as? [String: Any])
    XCTAssertEqual(Set(output.keys), Set(["envelopes", "result", "changed"]))
    XCTAssertEqual(Set(try XCTUnwrap(output["result"] as? [String: Any]).keys), Set(["task"]))
    let roundTrip = try JSONDecoder().decode(NativeResponse.self, from: wire(response))
    XCTAssertEqual(roundTrip.envelopes, response.envelopes)
    XCTAssertEqual(roundTrip.result.task, response.result.task)
  }
}
