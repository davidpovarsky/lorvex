import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexWorkflow
import LorvexCloudNativeCore
import XCTest

/// The original public get_task authority, observed without changing its code.
/// The JSON projection below is exactly HanlinHost.taskData's three reminder fields.
final class TaskActiveReminderReadObservationTests: XCTestCase {
  func testOriginalActiveReminderProjectionMatchesFrozenHTTPFixtures() throws {
    let cloud = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf:
      cloud.appendingPathComponent("fixtures/task-active-reminder-inputs-v1.json"))) as? [String: Any])
    XCTAssertEqual(input["format"] as? String, "original-task-active-reminder-inputs-v1")
    let fixtures = try XCTUnwrap(input["fixtures"] as? [[String: Any]])
    XCTAssertEqual(fixtures.count, 7)
    let outputPath = ProcessInfo.processInfo.environment["LORVEX_TASK_REMINDER_OBSERVATION_OUTPUT"]
    let frozenURL = cloud.appendingPathComponent("fixtures/task-active-reminder-observation-v1.json")
    let frozen: [String: [String: Any]]
    if FileManager.default.fileExists(atPath: frozenURL.path) {
      let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: frozenURL)) as? [String: Any])
      XCTAssertEqual(object["input_sha256"] as? String,
        "0d33bf363abe91fdfd2d396eb964a7f665e8704a64b673383e30732d1aa374b6")
      let values = try XCTUnwrap(object["fixtures"] as? [[String: Any]])
      XCTAssertEqual(values.count, fixtures.count)
      frozen = Dictionary(uniqueKeysWithValues: try values.map {
        (try XCTUnwrap($0["name"] as? String), $0)
      })
    } else {
      guard let outputPath, !outputPath.isEmpty else {
        return XCTFail("Freeze an actual passing original-native observation before ordinary acceptance")
      }
      frozen = [:]
    }

    var observations: [[String: Any]] = []
    for fixture in fixtures {
      let name = try XCTUnwrap(fixture["name"] as? String)
      let id = try XCTUnwrap(fixture["task_id"] as? String)
      let expectedIDs = try XCTUnwrap(fixture["expected_active_ids"] as? [String])
      let envelopes = try JSONDecoder().decode([SyncEnvelope].self,
        from: JSONSerialization.data(withJSONObject: XCTUnwrap(fixture["envelopes"])))
      let store = try Bootstrap.store()
      try store.writer.write { db in
        let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())
        for envelope in envelopes {
          try envelope.validate().get()
          guard case .applied = try Apply.applyEnvelope(db, registry: registry, envelope: envelope) else {
            XCTFail("Original Apply must accept the genuine schema-v5 fixture: \(name)")
            throw NativeError.invalidRequest("original reminder fixture was not applied")
          }
        }
      }

      let fields: [[String: Any]] = try store.writer.read { db in
        let before = try Int.fetchOne(db, sql: "SELECT total_changes()")
        let single = try TaskResponse.loadEnrichedTaskJSON(db, taskId: TaskId.parse(id).get())
        let batch = try TaskResponse.loadEnrichedTasksJSON(db, taskIds: [id, id])
        XCTAssertEqual(batch, [single, single], "Original single and bulk projections agree: \(name)")
        guard case .object(let task) = single, case .array(let reminders) = task["reminders"] else {
          throw NativeError.invalidRequest("original enriched reminder array is missing")
        }
        let taskRich = fixture["task_rich_content"] as? String
        XCTAssertEqual(task["rich_content"], taskRich.map(JSONValue.string) ?? .null, name)
        let projected = try reminders.map { value -> [String: Any] in
          guard case .object(let row) = value,
            case .string(let reminderID) = row["id"],
            case .string(let at) = row["reminder_at"] else {
            throw NativeError.invalidRequest("original reminder projection has invalid fields")
          }
          let rich: Any
          switch row["rich_content"] {
          case .some(.string(let text)): rich = text
          case .none, .some(.null): rich = NSNull()
          default: throw NativeError.invalidRequest("original rich state has an invalid type")
          }
          return ["id": reminderID, "reminder_at": at, "rich_content": rich]
        }
        XCTAssertEqual(projected.compactMap { $0["id"] as? String }, expectedIDs, name)
        let reminderEnvelopes = envelopes.filter { $0.entityType == .taskReminder }
        XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM task_reminders"),
          reminderEnvelopes.count, "Hidden reminders remain stored: \(name)")
        for envelope in reminderEnvelopes {
          let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(envelope.payload.utf8)) as? [String: Any])
          for column in ["rich_content", "cancelled_at", "dismissed_at", "reminder_at"] {
            XCTAssertEqual(try String.fetchOne(db,
              sql: "SELECT \(column) FROM task_reminders WHERE id = ?", arguments: [envelope.entityId]),
              raw[column] as? String, "Original read preserves stored \(column): \(name)")
          }
        }
        XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT total_changes()"), before, name)
        XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox"), 0, name)
        return projected
      }
      if let expected = frozen[name] {
        XCTAssertEqual(expected["task_id"] as? String, id, name)
        XCTAssertEqual(try XCTUnwrap(expected["expected"] as? [[String: Any]]) as NSArray,
          fields as NSArray, name)
      } else if !frozen.isEmpty {
        XCTFail("Missing frozen original observation: \(name)")
      }
      observations.append(["name": name, "task_id": id, "expected": fields])
    }
    if let outputPath {
      let output: [String: Any] = [
        "format": "original-task-active-reminder-observation-v1",
        "base_source": "ce354edb427b61662d9f5bac2095d229f513e7e3",
        "input_sha256": "0d33bf363abe91fdfd2d396eb964a7f665e8704a64b673383e30732d1aa374b6",
        "authority": "Original Bootstrap/Apply/TaskResponse.loadEnrichedTaskJSON and loadEnrichedTasksJSON",
        "public_projection": "Original LorvexHanlinHost.taskData reminder id/reminder_at/rich_content",
        "fixtures": observations]
      try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys, .prettyPrinted])
        .write(to: URL(fileURLWithPath: outputPath), options: [.atomic])
    }
  }
}
