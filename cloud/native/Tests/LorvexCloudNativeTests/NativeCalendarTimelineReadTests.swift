import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexCloudNativeCore
import XCTest

final class NativeCalendarTimelineReadTests: XCTestCase {
  private func fixtures() throws -> [[String: Any]] {
    let cloud = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: cloud.appendingPathComponent(
      "fixtures/calendar-public-parity-observation-v1.json"))
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    return try XCTUnwrap(object["fixtures"] as? [[String: Any]])
  }
  private func fixture(_ name: String) throws -> [String: Any] {
    try XCTUnwrap(fixtures().first { $0["name"] as? String == name })
  }
  private func inputs(_ fixture: [String: Any]) throws -> [SyncEnvelope] {
    try JSONDecoder().decode([SyncEnvelope].self,
      from: JSONSerialization.data(withJSONObject: XCTUnwrap(fixture["envelopes"])))
  }
  private func request(_ envelopes: [SyncEnvelope], from: String = "2026-12-04",
    to: String? = "2026-12-06", timezone: String? = "Asia/Jerusalem",
    contract: String? = "calendar_timeline_read_v1", action: String = "read_calendar_timeline",
    device: String = "lorvex-cloud-server", now: String? = nil, scope: String? = nil,
    observed: [String]? = nil, dependency: String? = nil
  ) -> NativeRequest {
    NativeRequest(envelopes: envelopes, action: action,
      arguments: .init(id: from, dependsOnId: dependency, date: to),
      deviceId: device, now: now, timezone: timezone,
      snapshotScope: scope, observedVersions: observed, commandContract: contract)
  }
  private func publicFields(_ event: NativeCalendarTimelineReadResponse.Event) -> [String: Any] {
    ["id": event.id, "title": event.title, "startDate": event.startDate,
      "startTime": event.startTime as Any? ?? NSNull(), "endDate": event.endDate as Any? ?? NSNull(),
      "endTime": event.endTime as Any? ?? NSNull(), "allDay": event.allDay,
      "source": event.source, "location": event.location as Any? ?? NSNull()]
  }
  private func metadata(_ store: LorvexStore) throws -> [String] {
    try store.writer.read { db in
      try String.fetchAll(db, sql: "SELECT key || '=' || value FROM sync_checkpoints ORDER BY key") +
        ["outbox=\(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox") ?? -1)"]
    }
  }
  private func replacePayload(_ envelope: SyncEnvelope, _ change: (inout [String: Any]) -> Void)
    throws -> SyncEnvelope {
    var result = envelope
    var payload = try XCTUnwrap(JSONSerialization.jsonObject(
      with: Data(envelope.payload.utf8)) as? [String: Any])
    change(&payload)
    result.payload = String(decoding: try JSONSerialization.data(
      withJSONObject: payload, options: [.sortedKeys]), as: UTF8.self)
    return result
  }

  func testEveryFrozenOriginalPublicFixtureIncludingPreferenceOverride() throws {
    for fixture in try fixtures() {
      let capture = try inputs(fixture), from = try XCTUnwrap(fixture["from"] as? String),
        to = try XCTUnwrap(fixture["to"] as? String)
      let response = try NativeCalendarTimelineRead.execute(request(capture, from: from, to: to))
      XCTAssertEqual(response.commandContract, "calendar_timeline_read_v1")
      XCTAssertEqual(response.result.status, .materialized, "\(fixture["name"]!)")
      XCTAssertEqual(response.result.requestTimezone, "Asia/Jerusalem")
      let events = try XCTUnwrap(response.result.events)
      let projected: [String: Any] = ["events": events.map(publicFields), "truncated": false]
      let expected = try XCTUnwrap(fixture["expected"] as? [String: Any])
      XCTAssertEqual(projected as NSDictionary, expected as NSDictionary, "\(fixture["name"]!)")
      for event in events {
        let row = try XCTUnwrap(capture.first {
          $0.entityType == .calendarEvent && $0.entityId == event.sourceRowID
        })
        XCTAssertEqual(event.sourceVersion, row.version.syncVersionString)
        XCTAssertEqual(row.operation, .upsert)
      }
    }
  }

  func testAccountFallbackUsesOriginalTimezoneWithoutWritingPreferenceClockOrOutbox() throws {
    let capture = try inputs(fixture("timezone_crosses_query_day")).filter { $0.entityType == .calendarEvent }
    let store = try Bootstrap.store(), before = try metadata(store)
    let output = try NativeCalendarTimelineRead.materialize(capture, from: "2026-12-04", to: "2026-12-04",
      requestTimezone: "Asia/Jerusalem", fallbackTimezone: "Asia/Jerusalem", in: store)
    XCTAssertEqual(output.result.status, .materialized)
    XCTAssertEqual(output.result.events?.map(\.startTime), ["09:30"])
    XCTAssertEqual(try metadata(store), before)
    XCTAssertNil(try store.writer.read { db in
      try String.fetchOne(db, sql: "SELECT value FROM preferences WHERE key = 'timezone'")
    })
  }

  func testNaturalInheritUsesMasterMetadataAndReplacementUsesDecisionMetadata() throws {
    let capture = try inputs(fixture("cancel_replace_inherit_decisions"))
    let result = try NativeCalendarTimelineRead.execute(request(capture)).result
    let events = try XCTUnwrap(result.events)
    XCTAssertEqual(events.count, 2)
    let master = try XCTUnwrap(capture.first { $0.entityType == .calendarEvent &&
      (try? JSONSerialization.jsonObject(with: Data($0.payload.utf8)) as? [String: Any])?["recurrence"] is String })
    XCTAssertEqual(events[0].sourceRowID, master.entityId)
    XCTAssertEqual(events[0].sourceVersion, master.version.syncVersionString)
    XCTAssertNil(events[0].occurrenceState)
    XCTAssertEqual(events[1].sourceRowID, events[1].id)
    XCTAssertEqual(events[1].occurrenceState, "replacement")
    XCTAssertEqual(events[1].eventID, master.entityId)
  }

  func testDeletedRootDoesNotHideSurvivingDurableTailOrRecreateRoot() throws {
    var capture = try inputs(fixture("durable_cutover_partitions_lineage"))
    let index = try XCTUnwrap(capture.firstIndex { $0.entityType == .calendarEvent &&
      $0.entityId == "01966a3f-7c8b-7d4e-8f3a-00000000008c" })
    let rootID = capture[index].entityId
    capture[index].operation = .delete
    capture[index].payload = "{\"version\":\"\(capture[index].version.syncVersionString)\"}"
    let store = try Bootstrap.store(), before = try metadata(store)
    let result = try NativeCalendarTimelineRead.materialize(capture, from: "2026-12-03", to: "2026-12-05",
      requestTimezone: "UTC", fallbackTimezone: "UTC", in: store).result
    XCTAssertEqual(result.status, .materialized)
    XCTAssertEqual(result.events?.map(\.title), ["Tail", "Tail"])
    XCTAssertEqual(result.events?.map(\.startDate), ["2026-12-04", "2026-12-05"])
    XCTAssertEqual(try metadata(store), before)
    XCTAssertNil(try store.writer.read { db in
      try String.fetchOne(db, sql: "SELECT id FROM calendar_events WHERE id = ?", arguments: [rootID])
    })
  }

  func testContractDatesContextDuplicatesAndUnrelatedEntitiesFailClosed() throws {
    let capture = try inputs(fixture("plain_original_timeline_order"))
    let event = try XCTUnwrap(capture.first { $0.entityType == .calendarEvent })
    var task = event; task.entityType = .task
    let requests = [
      request(capture, contract: nil), request(capture, contract: "other"),
      request(capture, action: "start_task"), request(capture, from: "2026-02-31"),
      request(capture, to: nil), request(capture, to: "2026-12-03"),
      request(capture, timezone: nil), request(capture, timezone: "Definitely/Invalid"),
      request(capture, device: ""), request(capture, now: "2026-12-04T00:00:00Z"),
      request(capture, scope: "independent_tasks_v2"), request(capture, observed: []),
      request(capture, dependency: event.entityId), request([event,event]), request([task])
    ]
    for input in requests {
      XCTAssertThrowsError(try NativeCalendarTimelineRead.execute(input)) {
        XCTAssertTrue($0 is NativeError)
      }
    }
  }

  func testFutureSchemaAndOriginalUnusableClockStayExplicitWithoutPartialEvents() throws {
    let capture = try inputs(fixture("plain_original_timeline_order"))
    var future = try XCTUnwrap(capture.first { $0.entityType == .calendarEvent })
    future.payloadSchemaVersion = LorvexVersion.payloadSchemaVersion + 2
    let deferred = try NativeCalendarTimelineRead.execute(request([future])).result
    XCTAssertEqual(deferred.status, .deferred); XCTAssertEqual(deferred.reason, .schemaTooNew)
    XCTAssertNil(deferred.events)
    var clock = try XCTUnwrap(capture.first { $0.entityType == .calendarEvent })
    clock.version = try Hlc(physicalMs: Hlc.maxOperationalWirePhysicalMs,
      counter: Hlc.maxCounter, deviceSuffix: "1111111111111111")
    let raw = clock.version.syncVersionString
    clock = try replacePayload(clock) { $0["version"] = raw }
    let held = try NativeCalendarTimelineRead.execute(request([clock])).result
    XCTAssertEqual(held.status, .deferred); XCTAssertEqual(held.reason, .operationallyUnusableHlc)
    XCTAssertNil(held.events)
  }

  func testOriginalRepairAndInvalidPayloadDoNotBecomeRawFallbackTimeline() throws {
    var capture = try inputs(fixture("plain_original_timeline_order"))
    let index = try XCTUnwrap(capture.firstIndex { $0.entityType == .preference })
    // The original upsert-only timezone authority requires a real reassertion;
    // a read must not fulfill that repair or publish a partial snapshot.
    capture[index].operation = .delete
    let store = try Bootstrap.store(), before = try metadata(store)
    let deferred = try NativeCalendarTimelineRead.materialize(capture,
      from: "2026-12-04", to: "2026-12-06",
      requestTimezone: "UTC", fallbackTimezone: "UTC", in: store).result
    XCTAssertEqual(deferred.status, .deferred)
    XCTAssertEqual(deferred.reason, .reconciliationRequired)
    XCTAssertNil(deferred.events)
    XCTAssertEqual(try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM calendar_events") }, 0)
    XCTAssertEqual(try metadata(store), before)
    let event = try XCTUnwrap(inputs(fixture("plain_original_timeline_order")).first { $0.entityType == .calendarEvent })
    let invalid = try replacePayload(event) { $0["start_date"] = "2026-02-31" }
    let refused = try NativeCalendarTimelineRead.execute(request([invalid])).result
    XCTAssertEqual(refused.status, .refused); XCTAssertEqual(refused.reason, .invalidPayload)
    XCTAssertNil(refused.events)
  }

  func testOriginalOrphanDecisionIsStoredButInvisibleWithoutInventedRepair() throws {
    let capture = try inputs(fixture("cancel_replace_inherit_decisions"))
    let decision = try XCTUnwrap(capture.first { $0.entityType == .calendarEvent &&
      (try? JSONSerialization.jsonObject(with: Data($0.payload.utf8)) as? [String: Any])?["occurrence_state"] as? String == "replacement" })
    // Independent original Apply/query control establishes the soft-reference policy.
    let original = try Bootstrap.store()
    try original.writer.write { db in
      let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())
      guard case .applied = try Apply.applyEnvelope(db, registry: registry, envelope: decision) else {
        return XCTFail("The original orphan fixture must apply without a repair")
      }
    }
    let expected = try original.writer.read { db in
      try CalendarTimelineQueries.getCalendarTimeline(db, from: "2026-12-04", to: "2026-12-06",
        accessMode: .off, anchorTimezone: "UTC")
    }
    XCTAssertEqual(expected, [])
    let store = try Bootstrap.store(), before = try metadata(store)
    let actual = try NativeCalendarTimelineRead.materialize([decision],
      from: "2026-12-04", to: "2026-12-06",
      requestTimezone: "UTC", fallbackTimezone: "UTC", in: store).result
    XCTAssertEqual(actual.status, .materialized)
    XCTAssertNil(actual.reason)
    XCTAssertEqual(actual.events?.count, expected.count)
    XCTAssertEqual(try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM calendar_events") }, 1)
    XCTAssertEqual(try metadata(store), before)
  }

  func testOriginalDatabaseFailurePropagatesAndReadDoesNotSwallowIt() throws {
    let capture = try inputs(fixture("plain_original_timeline_order"))
    let store = try Bootstrap.store(), before = try metadata(store)
    try store.writer.write { db in
      try db.execute(sql: """
        CREATE TRIGGER calendar_read_fixture_abort BEFORE INSERT ON calendar_events
        BEGIN SELECT RAISE(ABORT, 'calendar read fixture database failure'); END;
        """)
    }
    XCTAssertThrowsError(try NativeCalendarTimelineRead.materialize(capture,
      from: "2026-12-04", to: "2026-12-06",
      requestTimezone: "UTC", fallbackTimezone: "UTC", in: store))
    XCTAssertEqual(try metadata(store), before)
  }

  func testResponseHasOnlyAcknowledgmentProjectionAndNoMutationEnvelope() throws {
    let output = try NativeCalendarTimelineRead.execute(request([]))
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(output)) as? [String: Any])
    XCTAssertEqual(Set(object.keys), Set(["command_contract", "result"]))
    let result = try XCTUnwrap(object["result"] as? [String: Any])
    XCTAssertEqual(Set(result.keys), Set(["from","to","request_timezone","status","events","reason"]))
    XCTAssertTrue(result["reason"] is NSNull)
    XCTAssertEqual(result["status"] as? String, "materialized")
    XCTAssertEqual((result["events"] as? [Any])?.count, 0)
  }
}
