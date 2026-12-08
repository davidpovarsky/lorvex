import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexCloudNativeCore
import XCTest

/// Observe the public Hanlin get_event authority, not the raw mutation read-back.
/// Expected visibility and public fields are obtained from the original store query.
final class CalendarEventLookupParityObservationTests: XCTestCase {
  private func fixtures() throws -> [[String: Any]] {
    let cloud = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: cloud.appendingPathComponent(
      "fixtures/calendar-public-parity-observation-v1.json"))
    let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    return try XCTUnwrap(root["fixtures"] as? [[String: Any]])
  }

  private func capture(_ name: String) throws -> [SyncEnvelope] {
    let fixture = try XCTUnwrap(fixtures().first { $0["name"] as? String == name })
    return try JSONDecoder().decode([SyncEnvelope].self,
      from: JSONSerialization.data(withJSONObject: XCTUnwrap(fixture["envelopes"])))
  }

  private func payload(_ envelope: SyncEnvelope) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(
      with: Data(envelope.payload.utf8)) as? [String: Any])
  }

  private func decision(_ capture: [SyncEnvelope], _ state: String) throws -> SyncEnvelope {
    try XCTUnwrap(capture.first {
      $0.entityType == .calendarEvent &&
        (try? payload($0)["occurrence_state"] as? String) == state
    })
  }

  private func changingPayload(_ capture: [SyncEnvelope], id: String,
    field: String, value: String
  ) throws -> [SyncEnvelope] {
    try capture.map { envelope in
      guard envelope.entityId == id, envelope.entityType == .calendarEvent else { return envelope }
      var changed = envelope, object = try payload(envelope)
      object[field] = value
      changed.payload = String(decoding: try JSONSerialization.data(
        withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
      return changed
    }
  }

  /// Exact nine-field mapping of the original CalendarEventRow deserializer
  /// followed by LorvexHanlinHost.eventData. No recurrence/visibility logic here.
  private func publicEvent(_ row: CalendarEventRow) -> [String: Any] {
    ["id": row.id, "title": row.title, "startDate": row.startDate.asString,
     "startTime": row.startTime?.asString as Any? ?? NSNull(),
     "endDate": row.endDate?.asString as Any? ?? NSNull(),
     "endTime": row.endTime?.asString as Any? ?? NSNull(),
     "allDay": row.allDay, "source": "canonical",
     "location": row.location as Any? ?? NSNull()]
  }

  private func observe(_ name: String, capture: [SyncEnvelope], id: String,
    visible: Bool, stored: Bool = true
  ) throws -> [String: Any] {
    let store = try Bootstrap.store()
    try store.writer.write { db in
      let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())
      for envelope in capture {
        try envelope.validate().get()
        let result = try Apply.applyEnvelope(db, registry: registry, envelope: envelope)
        guard case .applied = result else {
          XCTFail("The original Apply must accept the observation fixture: \(name): \(result)")
          throw NativeError.invalidRequest("observation fixture did not apply")
        }
      }
    }
    let result = try store.writer.read { db -> CalendarEventRow? in
      XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox"), 0, name)
      let before = try Int.fetchOne(db, sql: "SELECT total_changes()")
      let raw = try CalendarTimelineQueries.getStoredCalendarEvent(db, id: id)
      XCTAssertEqual(raw != nil, stored, name)
      let event = try CalendarTimelineQueries.getCalendarEvent(db, id: id)
      XCTAssertEqual(event != nil, visible, name)
      XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT total_changes()"), before, name)
      XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox"), 0, name)
      return event
    }
    let wire = try JSONSerialization.jsonObject(with: JSONEncoder().encode(capture))
    return ["name": name, "lookup_id": id, "envelopes": wire, "stored": stored,
      "expected": result.map(publicEvent) as Any? ?? NSNull()]
  }

  func testOriginalGetEventVisibilityProducesExactHTTPFixtures() throws {
    let plain = try capture("plain_original_timeline_order")
    let decisions = try capture("cancel_replace_inherit_decisions")
    let root = try XCTUnwrap(decisions.first { $0.entityType == .calendarEvent &&
      (try? payload($0)["recurrence"] as? String) != nil })
    let replacement = try decision(decisions, "replacement")
    let cancelled = try decision(decisions, "cancelled")
    let inherit = try decision(decisions, "inherit")
    var output: [[String: Any]] = []
    output.append(try observe("ordinary_visible_event", capture: plain,
      id: XCTUnwrap(plain.first { $0.entityType == .calendarEvent }).entityId, visible: true))
    output.append(try observe("visible_series_master", capture: decisions, id: root.entityId, visible: true))
    output.append(try observe("visible_current_replacement", capture: decisions,
      id: replacement.entityId, visible: true))
    output.append(try observe("cancelled_decision_is_not_visible", capture: decisions,
      id: cancelled.entityId, visible: false))
    output.append(try observe("inherit_decision_is_not_visible", capture: decisions,
      id: inherit.entityId, visible: false))
    output.append(try observe("orphan_replacement_is_not_visible", capture: [replacement],
      id: replacement.entityId, visible: false))
    output.append(try observe("stale_generation_replacement_is_not_visible",
      capture: changingPayload(decisions, id: root.entityId, field: "recurrence_generation",
        value: "1796360390000_0100_1111111111111111"),
      id: replacement.entityId, visible: false))
    output.append(try observe("off_grid_replacement_is_not_visible",
      capture: changingPayload(decisions, id: root.entityId, field: "recurrence",
        value: #"{"FREQ":"DAILY","INTERVAL":3}"#),
      id: replacement.entityId, visible: false))
    output.append(try observe("missing_event_control", capture: [],
      id: "01966a3f-7c8b-7d4e-8f3a-00000000ffff", visible: false, stored: false))
    XCTAssertEqual(output.count, 9)
    if let path = ProcessInfo.processInfo.environment["LORVEX_EVENT_LOOKUP_FIXTURE_OUTPUT"] {
      let object: [String: Any] = [
        "format": "original_public_get_event_observation_v1",
        "base_source": "784b84cfb3114d97754843d11bae89dc9e0e8318",
        "authority": "LorvexHanlinHost.get_event -> SwiftLorvexCoreService.getCalendarEvent -> CalendarTimelineQueries.getCalendarEvent",
        "execution_scope": "Original native Bootstrap/registry/Apply/query; Apple host guard and field mapping source-bound, not Apple runtime executed",
        "provider_scope": "No device-local provider mirror populated or claimed",
        "fixtures": output
      ]
      try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted])
        .write(to: URL(fileURLWithPath: path), options: [.atomic])
    }
    print("CALENDAR_GET_EVENT_ORIGINAL_OBSERVATION scenarios=\(output.count)")
  }


  func testOriginalMissingCutoverDefersWithoutInventingAStoredHiddenTail() throws {
    let durable = try capture("durable_cutover_partitions_lineage")
    let tail = try XCTUnwrap(durable.first { $0.entityType == .calendarEvent &&
      (try? payload($0)["series_cutover_id"] as? String) != nil })
    let withoutBoundary = durable.filter { $0.entityType != .calendarSeriesCutover }
    let store = try Bootstrap.store()
    try store.writer.write { db in
      let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())
      for envelope in withoutBoundary {
        try envelope.validate().get()
        let result = try Apply.applyEnvelope(db, registry: registry, envelope: envelope)
        if envelope.entityType == .calendarEvent && envelope.entityId == tail.entityId {
          guard case .deferred(.missingDependency(let kind, let id)) = result else {
            return XCTFail("The original tail must remain deferred until its actual cutover arrives")
          }
          XCTAssertEqual(kind, .calendarSeriesCutover)
          XCTAssertEqual(id, tail.entityId)
        } else {
          guard case .applied = result else {
            return XCTFail("The original prerequisite fixture must apply: \(result)")
          }
        }
      }
    }
    try store.writer.read { db in
      let before = try Int.fetchOne(db, sql: "SELECT total_changes()")
      XCTAssertNil(try CalendarTimelineQueries.getStoredCalendarEvent(db, id: tail.entityId))
      XCTAssertNil(try CalendarTimelineQueries.getCalendarEvent(db, id: tail.entityId))
      XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox"), 0)
      XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT total_changes()"), before)
    }
  }
}
