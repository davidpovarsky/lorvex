import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexCloudNativeCore
import XCTest

final class NativeCalendarEventReadTests: XCTestCase {
  private var cloud: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
  }
  private func fixtures(_ file: String = "calendar-event-lookup-parity-observation-v1.json")
    throws -> [[String: Any]] {
    let bytes = try Data(contentsOf: cloud.appendingPathComponent("fixtures/" + file))
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    return try XCTUnwrap(object["fixtures"] as? [[String: Any]])
  }
  private func capture(_ fixture: [String: Any]) throws -> [SyncEnvelope] {
    let all = try JSONDecoder().decode([SyncEnvelope].self,
      from: JSONSerialization.data(withJSONObject: XCTUnwrap(fixture["envelopes"])))
    // The public stored-event getter has no timezone or unrelated-entity input.
    // The frozen expected public result is unchanged.
    return all.filter { [.calendarEvent, .calendarSeriesCutover].contains($0.entityType) }
  }
  private func first() throws -> (String, [SyncEnvelope]) {
    let fixture = try XCTUnwrap(fixtures().first)
    return (try XCTUnwrap(fixture["lookup_id"] as? String), try capture(fixture))
  }
  private func request(_ envelopes: [SyncEnvelope], id: String,
    action: String = "read_calendar_event", contract: String? = "calendar_event_read_v1",
    device: String = "lorvex-cloud-server", now: String? = nil, timezone: String? = nil,
    scope: String? = nil, observed: [String]? = nil, dependency: String? = nil,
    date: String? = nil
  ) -> NativeRequest {
    .init(envelopes: envelopes, action: action,
      arguments: .init(id: id, dependsOnId: dependency, date: date),
      deviceId: device, now: now, timezone: timezone, snapshotScope: scope,
      observedVersions: observed, commandContract: contract)
  }
  private func publicFields(_ e: NativeCalendarEventReadResponse.Event) -> [String: Any] {
    ["id": e.id, "title": e.title, "startDate": e.startDate,
      "startTime": e.startTime as Any? ?? NSNull(), "endDate": e.endDate as Any? ?? NSNull(),
      "endTime": e.endTime as Any? ?? NSNull(), "allDay": e.allDay,
      "source": e.source, "location": e.location as Any? ?? NSNull()]
  }
  private func metadata(_ store: LorvexStore) throws -> [String] {
    try store.writer.read { db in
      try String.fetchAll(db, sql: "SELECT key || '=' || value FROM sync_checkpoints ORDER BY key") +
        ["outbox=\(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox") ?? -1)"]
    }
  }
  private func replacePayload(_ envelope: SyncEnvelope, _ change: (inout [String: Any]) -> Void)
    throws -> SyncEnvelope {
    var e = envelope
    var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(e.payload.utf8)) as? [String: Any])
    change(&object)
    e.payload = String(decoding: try JSONSerialization.data(withJSONObject: object,
      options: [.sortedKeys]), as: UTF8.self)
    return e
  }

  func testAllNineFrozenOriginalPublicGetterFixturesAndCapturedVersionIdentity() throws {
    for fixture in try fixtures() {
      let id = try XCTUnwrap(fixture["lookup_id"] as? String), envelopes = try capture(fixture)
      let output = try NativeCalendarEventRead.execute(request(envelopes, id: id))
      XCTAssertEqual(output.commandContract, "calendar_event_read_v1")
      XCTAssertEqual(output.result.id, id)
      XCTAssertEqual(output.result.sourceVersion,
        envelopes.first { $0.entityType == .calendarEvent && $0.entityId == id }?.version.syncVersionString)
      XCTAssertEqual(output.result.status, .materialized, "\(fixture["name"]!)")
      XCTAssertNil(output.result.reason)
      if let expected = fixture["expected"] as? [String: Any] {
        XCTAssertEqual(try publicFields(XCTUnwrap(output.result.event)) as NSDictionary,
          expected as NSDictionary, "\(fixture["name"]!)")
      } else {
        XCTAssertTrue(fixture["expected"] is NSNull)
        XCTAssertNil(output.result.event, "\(fixture["name"]!)")
      }
    }
  }

  func testContractRejectsMutationContextAndUnrelatedOrDuplicateCapturedRows() throws {
    let (id, envelopes) = try first(), event = try XCTUnwrap(envelopes.first)
    var unrelated = event; unrelated.entityType = .task
    let bad = [
      request(envelopes, id: id, action: "get_event"),
      request(envelopes, id: id, contract: nil),
      request(envelopes, id: id, contract: "calendar_timeline_read_v1"),
      request(envelopes, id: ""), request(envelopes, id: String(repeating: "x", count: 129)),
      request(envelopes, id: id, device: ""), request(envelopes, id: id, now: "2026-12-04"),
      request(envelopes, id: id, timezone: "UTC"), request(envelopes, id: id, date: "2026-12-04"),
      request(envelopes, id: id, scope: "independent_tasks_v2"),
      request(envelopes, id: id, observed: []), request(envelopes, id: id, dependency: id),
      request([event,event], id: id), request([unrelated], id: id)
    ]
    for r in bad {
      XCTAssertThrowsError(try NativeCalendarEventRead.execute(r)) { XCTAssertTrue($0 is NativeError) }
    }
  }

  func testFutureSchemaAndOperationalClockRemainExplicitNotInvisibleOrRawFallback() throws {
    let (id, envelopes) = try first()
    var future = try XCTUnwrap(envelopes.first { $0.entityId == id })
    future.payloadSchemaVersion = LorvexVersion.payloadSchemaVersion + 2
    let a = try NativeCalendarEventRead.execute(request([future], id: id)).result
    XCTAssertEqual(a.status, .deferred); XCTAssertEqual(a.reason, .schemaTooNew)
    XCTAssertNil(a.event); XCTAssertEqual(a.sourceVersion, future.version.syncVersionString)
    var clock = try XCTUnwrap(envelopes.first { $0.entityId == id })
    clock.version = try Hlc(physicalMs: Hlc.maxOperationalWirePhysicalMs,
      counter: Hlc.maxCounter, deviceSuffix: "1111111111111111")
    let version = clock.version.syncVersionString
    clock = try replacePayload(clock) { $0["version"] = version }
    let b = try NativeCalendarEventRead.execute(request([clock], id: id)).result
    XCTAssertEqual(b.status, .deferred); XCTAssertEqual(b.reason, .operationallyUnusableHlc)
    XCTAssertNil(b.event); XCTAssertEqual(b.sourceVersion, version)
  }

  func testInvalidEnvelopeRefusalIsDistinctFromMissingEvent() throws {
    let (id, envelopes) = try first()
    var event = try XCTUnwrap(envelopes.first { $0.entityId == id })
    event.deviceId = ""
    let result = try NativeCalendarEventRead.execute(request([event], id: id)).result
    XCTAssertEqual(result.status, .refused); XCTAssertEqual(result.reason, .invalidEnvelope)
    XCTAssertNil(result.event)
  }

  func testInvalidPayloadRefusalIsDistinctFromMissingEvent() throws {
    let (id, envelopes) = try first(), event = try XCTUnwrap(envelopes.first { $0.entityId == id })
    let invalid = try replacePayload(event) { $0["start_date"] = "2026-02-31" }
    let result = try NativeCalendarEventRead.execute(request([invalid], id: id)).result
    XCTAssertEqual(result.status, .refused); XCTAssertEqual(result.reason, .invalidPayload)
    XCTAssertNil(result.event)
  }

  func testMissingCutoverDefersAndRollsBackCapturedRowsWithoutClockOrOutbox() throws {
    let fixture = try XCTUnwrap(fixtures("calendar-public-parity-observation-v1.json")
      .first { $0["name"] as? String == "durable_cutover_partitions_lineage" })
    let envelopes = try capture(fixture).filter { $0.entityType != .calendarSeriesCutover }
    let tail = try XCTUnwrap(envelopes.first {
      (try? JSONSerialization.jsonObject(with: Data($0.payload.utf8)) as? [String: Any])?["series_cutover_id"] is String
    })
    let store = try Bootstrap.store(), before = try metadata(store)
    let result = try NativeCalendarEventRead.materialize(envelopes, id: tail.entityId, in: store).result
    XCTAssertEqual(result.status, .deferred); XCTAssertEqual(result.reason, .reconciliationRequired)
    XCTAssertNil(result.event); XCTAssertEqual(try metadata(store), before)
    XCTAssertEqual(try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM calendar_events") }, 0)
  }

  func testDeletedTargetRetainsExactTombstoneAndDoesNotRecreateAnEvent() throws {
    let (id, envelopes) = try first()
    var event = try XCTUnwrap(envelopes.first { $0.entityId == id })
    event.operation = .delete
    event.payload = "{\"version\":\"\(event.version.syncVersionString)\"}"
    let store = try Bootstrap.store(), before = try metadata(store)
    let result = try NativeCalendarEventRead.materialize([event], id: id, in: store).result
    XCTAssertEqual(result.status, .materialized); XCTAssertNil(result.event); XCTAssertNil(result.reason)
    XCTAssertEqual(result.sourceVersion, event.version.syncVersionString)
    XCTAssertEqual(try store.writer.read { try Tombstone.getTombstone($0,
      entityType: EntityName.calendarEvent, entityId: id)?.version }, event.version.syncVersionString)
    XCTAssertEqual(try metadata(store), before)
  }

  func testMaterializedPublicFieldsNormalizeOnlyThroughOriginalApplyAndNeverMintAClock() throws {
    let (id, envelopes) = try first(), store = try Bootstrap.store(), before = try metadata(store)
    let preferencesBefore = try store.writer.read { db in
      try Row.fetchAll(db, sql: "SELECT * FROM preferences ORDER BY key")
    }
    let result = try NativeCalendarEventRead.materialize(envelopes, id: id, in: store).result
    XCTAssertEqual(result.status, .materialized)
    XCTAssertNil(result.event?.endDate)
    XCTAssertEqual(result.event?.endTime, "11:30")
    XCTAssertEqual(try metadata(store), before)
    // Original Bootstrap seeds default_list_id. Compare every actual preference
    // row instead of incorrectly assuming the original store begins empty.
    XCTAssertEqual(try store.writer.read {
      try Row.fetchAll($0, sql: "SELECT * FROM preferences ORDER BY key")
    }, preferencesBefore)
    XCTAssertNil(try store.writer.read {
      try String.fetchOne($0, sql: "SELECT value FROM preferences WHERE key = 'timezone'")
    })
  }

  func testOriginalDatabaseFailurePropagatesAndCapturedTransactionRollsBack() throws {
    let (id, envelopes) = try first(), store = try Bootstrap.store(), before = try metadata(store)
    try store.writer.write { db in
      try db.execute(sql: """
        CREATE TRIGGER event_read_fixture_abort BEFORE INSERT ON calendar_events
        BEGIN SELECT RAISE(ABORT, 'event read fixture database failure'); END;
        """)
    }
    XCTAssertThrowsError(try NativeCalendarEventRead.materialize(envelopes, id: id, in: store)) {
      XCTAssertTrue($0 is DatabaseError)
    }
    XCTAssertEqual(try metadata(store), before)
    XCTAssertEqual(try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM calendar_events") }, 0)
  }

  func testCapturedVersionMismatchDefersAndExactResponseHasNoMutationEnvelope() throws {
    let (id, envelopes) = try first(), store = try Bootstrap.store(), before = try metadata(store)
    try store.writer.write { db in
      try db.execute(sql: """
        CREATE TRIGGER event_read_fixture_version AFTER INSERT ON calendar_events
        BEGIN UPDATE calendar_events SET version='1796360390000_0999_1111111111111111' WHERE id=NEW.id; END;
        """)
    }
    let result = try NativeCalendarEventRead.materialize(envelopes, id: id, in: store).result
    XCTAssertEqual(result.status, .deferred); XCTAssertEqual(result.reason, .reconciliationRequired)
    XCTAssertNil(result.event); XCTAssertEqual(try metadata(store), before)
    let output = try NativeCalendarEventRead.execute(request([], id: id))
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(output)) as? [String: Any])
    XCTAssertEqual(Set(object.keys), Set(["command_contract","result"]))
    let value = try XCTUnwrap(object["result"] as? [String: Any])
    XCTAssertEqual(Set(value.keys), Set(["id","source_version","status","event","reason"]))
    for key in ["source_version","event","reason"] { XCTAssertTrue(value[key] is NSNull) }
    XCTAssertEqual(value["status"] as? String, "materialized")
  }
}
