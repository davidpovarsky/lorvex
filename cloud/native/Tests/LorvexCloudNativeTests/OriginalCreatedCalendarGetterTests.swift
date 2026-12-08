import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexCloudNativeCore
import XCTest

/// Independent original public-query oracle for existing cloud create/get tests.
/// It never calls NativeCalendarEventRead or replaces a cloud response.
final class OriginalCreatedCalendarGetterTests: XCTestCase {
  func testAllNineteenOriginalValidCreateInputsThroughOriginalPublicGetter() throws {
    let cloud = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let inputURL = cloud.appendingPathComponent("fixtures/calendar-created-event-input-v1.json")
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: inputURL)) as? [String: Any])
    XCTAssertEqual(object["format"] as? String, "actual-cloud-created-calendar-getter-inputs-v1")
    let fixtures = try XCTUnwrap(object["fixtures"] as? [[String: Any]])
    XCTAssertEqual(fixtures.count, 19)
    let outputPath = ProcessInfo.processInfo.environment["LORVEX_CREATED_EVENT_GETTER_OBSERVATION_OUTPUT"]
    let frozenURL = cloud.appendingPathComponent("fixtures/calendar-created-event-public-getter-v1.json")
    let frozen: [String: [String: Any]]
    if FileManager.default.fileExists(atPath: frozenURL.path) {
      let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: frozenURL)) as? [String: Any])
      XCTAssertEqual(data["input_sha256"] as? String,
        "1f65726ba95ff4ca9aad7f68c5d7aa2101e2b43128fb639413910bebd6cae57c")
      let values = try XCTUnwrap(data["fixtures"] as? [[String: Any]])
      XCTAssertEqual(values.count, fixtures.count)
      frozen = Dictionary(uniqueKeysWithValues: try values.map {
        (try XCTUnwrap($0["name"] as? String), $0)
      })
    } else {
      guard outputPath != nil else {
        return XCTFail("The original observation must be frozen before ordinary acceptance")
      }
      frozen = [:]
    }
    var observations: [[String: Any]] = []
    for fixture in fixtures {
      let name = try XCTUnwrap(fixture["name"] as? String)
      let id = try XCTUnwrap(fixture["lookup_id"] as? String)
      let envelopes = try JSONDecoder().decode([SyncEnvelope].self,
        from: JSONSerialization.data(withJSONObject: XCTUnwrap(fixture["envelopes"])))
      XCTAssertEqual(envelopes.count, 1)
      XCTAssertEqual(envelopes[0].entityType, .calendarEvent)
      XCTAssertEqual(envelopes[0].entityId, id)
      let store = try Bootstrap.store()
      try store.writer.write { db in
        let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())
        try envelopes[0].validate().get()
        guard case .applied = try Apply.applyEnvelope(db, registry: registry, envelope: envelopes[0]) else {
          return XCTFail("The actual original create fixture must apply: \(name)")
        }
      }
      let fields: [String: Any] = try store.writer.read { db in
        let before = try Int.fetchOne(db, sql: "SELECT total_changes()")
        let row = try XCTUnwrap(CalendarTimelineQueries.getCalendarEvent(db, id: id), name)
        XCTAssertEqual(row.id, id)
        XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT total_changes()"), before)
        XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox"), 0)
        return ["id": row.id, "title": row.title, "start_date": row.startDate.asString,
          "start_time": row.startTime?.asString as Any? ?? NSNull(),
          "end_date": row.endDate?.asString as Any? ?? NSNull(),
          "end_time": row.endTime?.asString as Any? ?? NSNull(),
          "all_day": row.allDay, "source": "canonical",
          "location": row.location as Any? ?? NSNull()]
      }
      let arguments = try XCTUnwrap(fixture["arguments"] as? [String: Any])
      if let expected = frozen[name] {
        XCTAssertEqual(try XCTUnwrap(expected["arguments"] as? [String: Any]) as NSDictionary,
          arguments as NSDictionary, name)
        XCTAssertEqual(try XCTUnwrap(expected["expected"] as? [String: Any]) as NSDictionary,
          fields as NSDictionary, name)
      } else if !frozen.isEmpty {
        XCTFail("Missing frozen original getter observation for \(name)")
      }
      observations.append(["name": name, "arguments": arguments, "expected": fields])
    }
    if let outputPath {
      let output: [String: Any] = ["format": "original-created-calendar-public-getter-v1",
        "input_sha256": "1f65726ba95ff4ca9aad7f68c5d7aa2101e2b43128fb639413910bebd6cae57c",
        "authority": "Original Bootstrap/EntityApplierRegistry/Apply/CalendarTimelineQueries.getCalendarEvent",
        "fixtures": observations]
      try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys, .prettyPrinted])
        .write(to: URL(fileURLWithPath: outputPath), options: [.atomic])
    }
  }
}
