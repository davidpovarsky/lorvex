import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexWorkflow
import LorvexCloudNativeCore
import XCTest

/// Observation-only oracle for the public HanlinHost "list_events" handler.
/// The handler calls loadCalendarTimeline, whose canonical authority is the
/// original CalendarTimelineQueries; no recurrence or comparison is implemented here.
final class CalendarToolParityObservationTests: XCTestCase {
  private let stamp = "2026-12-04T05:00:00.000Z"
  private let generation = "1796360390000_0001_1111111111111111"
  private func id(_ n: Int) -> String {
    "01966a3f-7c8b-7d4e-8f3a-" + String(format: "%012x", n)
  }
  private func version(_ n: Int) -> String {
    "1796360390000_" + String(format: "%04d", n) + "_1111111111111111"
  }
  private func envelope(_ kind: EntityKind, id: String, version: String,
                        fields: [String: Any]) throws -> SyncEnvelope {
    var fields = fields
    fields["version"] = version
    return SyncEnvelope(entityType: kind, entityId: id, operation: .upsert,
      version: try Hlc.parseCanonical(version),
      payloadSchemaVersion: LorvexVersion.payloadSchemaVersion,
      payload: String(decoding: try JSONSerialization.data(withJSONObject: fields,
        options: [.sortedKeys]), as: UTF8.self), deviceId: "calendar-parity-observation")
  }
  private func preference() throws -> SyncEnvelope {
    try envelope(.preference, id: "timezone", version: version(999),
      fields: ["key": "timezone", "value": "UTC", "updated_at": stamp])
  }
  private func event(_ n: Int, title: String, date: String,
    start: String? = "09:00", end: String? = "09:30",
    endDate: String? = nil, allDay: Bool = false, timezone: String? = "UTC",
    recurrence: String? = nil, entityID: String? = nil,
    seriesID: String? = nil, instance: String? = nil,
    state: String? = nil, cutoverID: String? = nil
  ) throws -> SyncEnvelope {
    let eventID = entityID ?? id(n), v = version(n)
    let occurrence = seriesID != nil
    let fields: [String: Any] = [
      "id": eventID, "title": title, "start_date": date,
      "start_time": start as Any? ?? NSNull(), "end_date": endDate ?? date,
      "end_time": end as Any? ?? NSNull(), "all_day": allDay,
      "timezone": timezone as Any? ?? NSNull(),
      "recurrence": recurrence as Any? ?? NSNull(),
      "occurrence_state": state as Any? ?? NSNull(),
      "recurrence_generation": (recurrence != nil || occurrence) ? generation as Any : NSNull(),
      "recurrence_instance_date": instance as Any? ?? NSNull(),
      "content_version": occurrence ? NSNull() : v as Any,
      "recurrence_topology_version": occurrence ? NSNull() : v as Any,
      "series_cutover_id": cutoverID as Any? ?? NSNull(),
      "series_id": seriesID as Any? ?? NSNull(),
      "event_type": "event", "location": "Synthetic location",
      "description": "Synthetic canonical calendar", "color": NSNull(),
      "person_name": NSNull(), "url": NSNull(), "attendees": NSNull(),
      "created_at": stamp, "updated_at": stamp,
    ]
    return try envelope(.calendarEvent, id: eventID, version: v, fields: fields)
  }
  private func decision(_ n: Int, series: String, instance: String,
                        state: String, date: String? = nil) throws -> SyncEnvelope {
    let decisionID = CalendarOccurrenceDecisionID.make(seriesId: series,
      recurrenceGeneration: generation, recurrenceInstanceDate: instance)
    return try event(n, title: state == "replacement" ? "Moved occurrence" : "Hidden \(state)",
      date: date ?? instance, start: "10:00", end: "10:30", entityID: decisionID,
      seriesID: series, instance: instance, state: state)
  }
  private func cutover(_ root: String, date: String, n: Int) throws -> SyncEnvelope {
    let cutoverID = CalendarSeriesCutoverID.make(lineageRootId: root, cutoverDate: date)
    return try envelope(.calendarSeriesCutover, id: cutoverID, version: version(n),
      fields: ["id": cutoverID, "lineage_root_id": root, "cutover_date": date,
        "state": "active", "created_at": stamp, "updated_at": stamp])
  }

  /// This is only the exact field projection from SwiftLorvexCalendarDeserializers.event
  /// followed by LorvexHanlinHost.eventData. The source receipt binds both implementations.
  private func publicEvent(_ item: CalendarTimelineItem) -> [String: Any] {
    ["id": item.id, "title": item.title, "startDate": item.startDate.asString,
     "startTime": item.startTime?.asString as Any? ?? NSNull(),
     "endDate": item.endDate?.asString as Any? ?? NSNull(),
     "endTime": item.endTime?.asString as Any? ?? NSNull(),
     "allDay": item.allDay, "source": item.source.rawValue,
     "location": item.location as Any? ?? NSNull()]
  }
  private func observe(_ name: String, from: String, to: String,
    inputs: [SyncEnvelope], check: ([CalendarTimelineItem]) throws -> Void
  ) throws -> [String: Any] {
    let store = try Bootstrap.store()
    let capture = [try preference()] + inputs
    try store.writer.write { db in
      let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())
      for envelope in capture {
        try envelope.validate().get()
        let result = try Apply.applyEnvelope(db, registry: registry, envelope: envelope)
        guard case .applied = result else {
          XCTFail("The original native store must accept the exact HTTP fixture: \(result)")
          throw NativeError.invalidRequest("fixture did not apply without reconciliation")
        }
      }
    }
    let output = try store.writer.read { db -> [CalendarTimelineItem] in
      XCTAssertEqual(try WorkflowTimezone.activeTimezoneName(db), "UTC")
      XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox"), 0)
      let before = try Int.fetchOne(db, sql: "SELECT total_changes()")
      // Provider calendars are device-local and absent in this synced canonical fixture.
      let accessMode = try DeviceStateRepo.readCalendarAiAccessMode(db)
      let result = try CalendarTimelineQueries.getCalendarTimeline(db,
        from: from, to: to, accessMode: accessMode,
        anchorTimezone: try XCTUnwrap(WorkflowTimezone.activeTimezoneName(db)))
      XCTAssertTrue(result.allSatisfy { $0.source == .canonical })
      XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT total_changes()"), before)
      return result
    }
    try check(output)
    let wire = try JSONSerialization.jsonObject(with: JSONEncoder().encode(capture))
    return ["name": name, "from": from, "to": to, "timezone": "UTC",
      "envelopes": wire, "expected": ["events": output.map(publicEvent), "truncated": false],
      "provider_scope": "No device-local provider mirror is populated or claimed"]
  }

  func testPublicCalendarToolAuthorityProducesExactSyntheticHTTPFixtures() throws {
    var fixtures: [[String: Any]] = []
    fixtures.append(try observe("empty_canonical_window", from: "2026-12-04", to: "2026-12-06",
      inputs: []) { XCTAssertEqual($0, []) })
    fixtures.append(try observe("plain_original_timeline_order", from: "2026-12-04", to: "2026-12-04",
      inputs: [
        event(101, title: "Later", date: "2026-12-04", start: "11:00", end: "11:30"),
        event(102, title: "Earlier", date: "2026-12-04", start: "09:00", end: "09:30")
      ]) { XCTAssertEqual($0.map(\.title), ["Earlier", "Later"]) })
    fixtures.append(try observe("recurring_master_before_window", from: "2026-12-04", to: "2026-12-06",
      inputs: [event(110, title: "Daily standup", date: "2026-12-01",
        recurrence: #"{"FREQ":"DAILY","INTERVAL":1}"#)]) { items in
      XCTAssertEqual(items.map { $0.startDate.asString }, ["2026-12-04", "2026-12-05", "2026-12-06"])
      XCTAssertEqual(items.map(\.id), ["2026-12-04", "2026-12-05", "2026-12-06"].map {
        CalendarOccurrenceDecisionID.make(seriesId: self.id(110),
          recurrenceGeneration: self.generation, recurrenceInstanceDate: $0)
      })
      XCTAssertTrue(items.allSatisfy { $0.eventId == self.id(110) })
    })
    fixtures.append(try observe("timezone_crosses_query_day", from: "2026-12-04", to: "2026-12-04",
      inputs: [event(120, title: "Pacific late event", date: "2026-12-03",
        start: "23:30", end: "23:45", timezone: "America/Los_Angeles")]) {
      XCTAssertEqual($0.map { $0.startDate.asString }, ["2026-12-04"])
      XCTAssertEqual($0.map { $0.startTime?.asString }, ["07:30"])
      XCTAssertEqual($0.map { $0.endTime?.asString }, ["07:45"])
    })
    let decisionRoot = id(130)
    fixtures.append(try observe("cancel_replace_inherit_decisions", from: "2026-12-04", to: "2026-12-06",
      inputs: [
        event(130, title: "Decision series", date: "2026-12-01",
          recurrence: #"{"FREQ":"DAILY","INTERVAL":1}"#),
        decision(131, series: decisionRoot, instance: "2026-12-04", state: "cancelled"),
        decision(132, series: decisionRoot, instance: "2026-12-05", state: "replacement", date: "2026-12-06"),
        decision(133, series: decisionRoot, instance: "2026-12-06", state: "inherit")
      ]) { items in
      XCTAssertEqual(items.map { $0.startDate.asString }, ["2026-12-06", "2026-12-06"])
      XCTAssertEqual(items.map(\.title), ["Decision series", "Moved occurrence"])
      XCTAssertEqual(items.map { $0.startTime?.asString }, ["09:00", "10:00"])
      XCTAssertEqual(items.map(\.id), ["2026-12-06", "2026-12-05"].map {
        CalendarOccurrenceDecisionID.make(seriesId: decisionRoot,
          recurrenceGeneration: self.generation, recurrenceInstanceDate: $0)
      })
    })
    let root = id(140)
    let boundary = CalendarSeriesCutoverID.make(lineageRootId: root, cutoverDate: "2026-12-04")
    fixtures.append(try observe("durable_cutover_partitions_lineage", from: "2026-12-03", to: "2026-12-05",
      inputs: [
        event(140, title: "Root", date: "2026-12-01", recurrence: #"{"FREQ":"DAILY","INTERVAL":1}"#),
        cutover(root, date: "2026-12-04", n: 141),
        event(142, title: "Tail", date: "2026-12-04", recurrence: #"{"FREQ":"DAILY","INTERVAL":1}"#,
          entityID: boundary, cutoverID: boundary)
      ]) { items in
      XCTAssertEqual(items.map { "\($0.title)@\($0.startDate.asString)" },
        ["Root@2026-12-03", "Tail@2026-12-04", "Tail@2026-12-05"])
      XCTAssertEqual(items.map(\.eventId), [root, boundary, boundary])
    })
    fixtures.append(try observe("inclusive_multiday_all_day_control", from: "2026-12-04", to: "2026-12-04",
      inputs: [event(150, title: "All day span", date: "2026-12-03",
        start: nil, end: nil, endDate: "2026-12-04", allDay: true)]) {
      XCTAssertEqual($0.map(\.id), [self.id(150)])
      XCTAssertEqual($0.map(\.allDay), [true])
    })
    if let path = ProcessInfo.processInfo.environment["LORVEX_CALENDAR_PARITY_FIXTURE_OUTPUT"] {
      let object: [String: Any] = [
        "format": "original_public_list_events_observation_v1",
        "base_source": "904b41f6a8a7776e500e9ef482a596ab7023844f",
        "native_authority": "LorvexHanlinHost.list_events -> loadCalendarTimeline -> CalendarTimelineQueries.getCalendarTimeline",
        "execution_scope": "Original native Bootstrap/registry/Apply/CalendarTimelineQueries executed; Apple host dispatch and field projection source-bound, not Apple runtime executed",
        "fixtures": fixtures
      ]
      try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted])
        .write(to: URL(fileURLWithPath: path), options: [.atomic])
    }
    print("CALENDAR_ORIGINAL_TOOL_OBSERVATION scenarios=\(fixtures.count) providerScope=canonicalOnly")
  }
}
