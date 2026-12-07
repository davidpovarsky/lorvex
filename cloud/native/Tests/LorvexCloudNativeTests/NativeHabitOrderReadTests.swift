import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexCloudNativeCore
import XCTest

public final class NativeHabitOrderReadTests: XCTestCase {
  private let day = "2026-12-04"
  private let stamp = "2026-12-04T05:00:00.000Z"

  private func id(_ n: Int) -> String {
    "01966a3f-7c8b-7d4e-8f3a-" + String(format: "%012x", n)
  }
  private func envelope(
    _ n: Int, name: String, position: Int64 = 0,
    schema: UInt32 = LorvexVersion.payloadSchemaVersion, rawVersion: String? = nil,
    extra: [String: Any] = [:]
  ) throws -> SyncEnvelope {
    let version = rawVersion ?? "1796360390000_" + String(format: "%04d", n) + "_1111111111111111"
    var payload: [String: Any] = [
      "id": id(n), "version": version, "name": name, "icon": "💧",
      "color": NSNull(), "cue": NSNull(), "day_of_month": NSNull(), "milestone_target": NSNull(),
      "frequency_type": "daily", "weekdays": [], "per_period_target": 1,
      "target_count": 3, "archived": false, "position": position,
      "created_at": stamp, "updated_at": stamp,
    ]
    for (key, value) in extra { payload[key] = value }
    return SyncEnvelope(entityType: .habit, entityId: id(n), operation: .upsert,
      version: try Hlc.parseCanonical(version), payloadSchemaVersion: schema,
      payload: String(decoding: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), as: UTF8.self),
      deviceId: "habit-order-fixture")
  }
  private func request(
    _ envelopes: [SyncEnvelope], action: String = "read_habit_order",
    contract: String? = "habit_order_read_v1", date: String = "2026-12-04",
    device: String = "lorvex-cloud-server", now: String? = nil,
    scope: String? = nil, observed: [String]? = nil
  ) -> NativeRequest {
    NativeRequest(envelopes: envelopes, action: action, arguments: .init(id: date),
      deviceId: device, now: now, snapshotScope: scope, observedVersions: observed,
      commandContract: contract)
  }
  private func metadata(_ store: LorvexStore) throws -> [String] {
    try store.writer.read { db in
      let checkpoints = try String.fetchAll(db,
        sql: "SELECT key || '=' || value FROM sync_checkpoints ORDER BY key")
      let outbox = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox") ?? -1
      return checkpoints + ["outbox=\(outbox)"]
    }
  }

  public func testOriginalUnicodeMaterializationAndSQLReturnOnlyCapturedIdentities() throws {
    let inputs = [
      try envelope(1, name: "Zeta", position: 9),
      try envelope(2, name: "alpha"),
      try envelope(3, name: "  E\u{0301}nergie  "),
      try envelope(4, name: "日本語"),
      try envelope(5, name: "עברית"),
      try envelope(6, name: "العربية"),
      try envelope(7, name: "🌱 Habit"),
      try envelope(8, name: "Łódź"),
      try envelope(9, name: "Ωμέγα"),
      try envelope(10, name: "हिन्दी"),
    ]
    let store = try Bootstrap.store(), before = try metadata(store)
    let output = try NativeHabitOrderRead.materialize(inputs, date: day, in: store)
    XCTAssertEqual(output.result.status, .materialized)
    XCTAssertEqual(output.result.orderedIDs,
      [id(2), id(3), id(8), id(9), id(5), id(6), id(10), id(4), id(7), id(1)])
    XCTAssertNil(output.result.reason)
    let third = id(3)
    XCTAssertEqual(try store.writer.read { db in
      try String.fetchOne(db, sql: "SELECT name FROM habits WHERE id = ?", arguments: [third])
    }, "Énergie", "The original sanitizer owns NFC and trimming")
    XCTAssertEqual(try metadata(store), before, "No clock or outbox may be authored")
  }

  public func testOriginalLookupCollisionIsExplicitReconciliationAndRollsBack() throws {
    let store = try Bootstrap.store(), before = try metadata(store)
    let inputs = [try envelope(1, name: "Straße"), try envelope(2, name: "STRASSE")]
    let output = try NativeHabitOrderRead.materialize(inputs, date: day, in: store)
    XCTAssertEqual(output.result.status, .deferred)
    XCTAssertEqual(output.result.reason, .reconciliationRequired)
    XCTAssertNil(output.result.orderedIDs)
    XCTAssertEqual(try store.writer.read { db in
      try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM habits")
    }, 0)
    XCTAssertEqual(try metadata(store), before)
  }

  public func testInvalidPayloadUsesOnlyOriginalTypedRefusalAndRollsBackWholeCapture() throws {
    let store = try Bootstrap.store(), before = try metadata(store)
    let output = try NativeHabitOrderRead.materialize(
      [envelope(1, name: "Valid"), envelope(2, name: " \t\n ")], date: day, in: store)
    XCTAssertEqual(output.result.status, .refused)
    XCTAssertEqual(output.result.reason, .invalidPayload)
    XCTAssertNil(output.result.orderedIDs)
    XCTAssertEqual(try store.writer.read { db in
      try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM habits")
    }, 0)
    XCTAssertEqual(try metadata(store), before)
  }

  public func testOriginalFutureSchemaAndClockDeferralsStayTyped() throws {
    let future = try envelope(1, name: "Future", schema: LorvexVersion.payloadSchemaVersion + 2)
    let deferred = try NativeHabitOrderRead.execute(request([future]))
    XCTAssertEqual(deferred.result.status, .deferred)
    XCTAssertEqual(deferred.result.reason, .schemaTooNew)
    let held = try Hlc(physicalMs: Hlc.maxOperationalWirePhysicalMs,
      counter: Hlc.maxCounter, deviceSuffix: "1111111111111111")
    let clock = try NativeHabitOrderRead.execute(
      request([envelope(2, name: "Held", rawVersion: held.description)]))
    XCTAssertEqual(clock.result.status, .deferred)
    XCTAssertEqual(clock.result.reason, .operationallyUnusableHlc)
    XCTAssertNil(clock.result.orderedIDs)
  }

  public func testContractIdentityAndUnrelatedSnapshotInputsFailClosed() throws {
    let valid = try envelope(1, name: "Valid")
    var task = valid; task.entityType = .task
    var deleted = valid; deleted.operation = .delete
    let requests = [
      request([valid], action: "complete_habit"), request([valid], contract: nil),
      request([valid], contract: "other_contract"), request([valid], date: "2026-02-31"),
      request([valid], device: ""), request([valid], now: stamp),
      request([valid], scope: "independent_tasks_for_habits_v1"),
      request([valid], observed: [valid.version.description]),
      request([valid, valid]), request([task]), request([deleted]),
    ]
    for input in requests {
      XCTAssertThrowsError(try NativeHabitOrderRead.execute(input)) { error in
        XCTAssertTrue(error is NativeError)
      }
    }
  }

  public func testMembershipOrVersionChangesCannotCreateAnOrderForCapturedRows() throws {
    let archived = try envelope(1, name: "Archived", extra: ["archived": true])
    let output = try NativeHabitOrderRead.execute(request([archived]))
    XCTAssertEqual(output.result.reason, .reconciliationRequired)
    XCTAssertNil(output.result.orderedIDs)

    let store = try Bootstrap.store()
    let newer = try envelope(2, name: "New", rawVersion: "1796360390000_0099_1111111111111111")
    XCTAssertEqual(try NativeHabitOrderRead.materialize([newer], date: day, in: store).result.status, .materialized)
    let older = try envelope(2, name: "Old")
    let stale = try NativeHabitOrderRead.materialize([older], date: day, in: store)
    XCTAssertEqual(stale.result.reason, .reconciliationRequired)
    XCTAssertNil(stale.result.orderedIDs)
    let retainedID = id(2)
    XCTAssertEqual(try store.writer.read { db in
      try String.fetchOne(db, sql: "SELECT name FROM habits WHERE id = ?", arguments: [retainedID])
    }, "New")
  }

  public func testOriginalDatabaseFailurePropagatesInsteadOfReturningCompatibilityOrder() throws {
    let store = try Bootstrap.store(), before = try metadata(store)
    try store.writer.write { db in
      try db.execute(sql: """
        CREATE TRIGGER habit_order_fixture_abort BEFORE INSERT ON habits
        BEGIN SELECT RAISE(ABORT, 'habit order fixture database failure'); END;
        """)
    }
    XCTAssertThrowsError(try NativeHabitOrderRead.materialize(
      [envelope(1, name: "Valid")], date: day, in: store)) { error in
        guard let original = error as? ApplyError else {
          XCTFail("Expected original ApplyError, received \(type(of: error))")
          return
        }
        if case .invalidPayload = original { XCTFail("Database failure is not invalid payload") }
    }
    XCTAssertEqual(try metadata(store), before)
  }

  public func testResponseAcknowledgmentHasNoPayloadClockOrMutationFields() throws {
    for inputs in [[], [try envelope(1, name: "One")]] {
      let response = try NativeHabitOrderRead.execute(request(inputs))
      let json = try XCTUnwrap(JSONSerialization.jsonObject(
        with: JSONEncoder().encode(response)) as? [String: Any])
      XCTAssertEqual(Set(json.keys), Set(["command_contract", "result"]))
      XCTAssertEqual(json["command_contract"] as? String, "habit_order_read_v1")
      let result = try XCTUnwrap(json["result"] as? [String: Any])
      XCTAssertEqual(Set(result.keys), Set(["date", "status", "ordered_ids", "reason"]))
      XCTAssertEqual(result["date"] as? String, day)
      XCTAssertEqual(result["ordered_ids"] as? [String], inputs.map(\.entityId))
      XCTAssertTrue(result["reason"] is NSNull)
    }
  }
}
