import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexWorkflow
import LorvexCloudNativeCore
import XCTest

/// Observes the unchanged original public TaskResponse/TaskEnrichment authority.
final class TaskTagOrderReadObservationTests: XCTestCase {
  func testOriginalTaskTagOrderMatchesFrozenHTTPFixtures() throws {
    let cloud = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf:
      cloud.appendingPathComponent("fixtures/task-tag-order-inputs-v1.json"))) as? [String: Any])
    XCTAssertEqual(input["format"] as? String, "original-task-tag-order-inputs-v1")
    let fixtures = try XCTUnwrap(input["fixtures"] as? [[String: Any]])
    XCTAssertEqual(fixtures.count, 7)
    let outputPath = ProcessInfo.processInfo.environment["LORVEX_TASK_TAG_OBSERVATION_OUTPUT"]
    let frozenURL = cloud.appendingPathComponent("fixtures/task-tag-order-observation-v1.json")
    var frozen: [String: [String: Any]] = [:]
    if FileManager.default.fileExists(atPath: frozenURL.path) {
      let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: frozenURL)) as? [String: Any])
      XCTAssertEqual(object["input_sha256"] as? String,
        "bd799d82173986bb7785f123e28be13c4c537af980c6e0135da84d7e3bec9727")
      let values = try XCTUnwrap(object["fixtures"] as? [[String: Any]])
      XCTAssertEqual(values.count, fixtures.count)
      frozen = Dictionary(uniqueKeysWithValues: try values.map {
        (try XCTUnwrap($0["name"] as? String), $0)
      })
    } else {
      guard let outputPath, !outputPath.isEmpty else {
        return XCTFail("Freeze an actual original-native observation before ordinary acceptance")
      }
    }
    var observations: [[String: Any]] = []
    for fixture in fixtures {
      let name = try XCTUnwrap(fixture["name"] as? String)
      let id = try XCTUnwrap(fixture["task_id"] as? String)
      let tagNames = try XCTUnwrap(fixture["tag_names"] as? [String])
      let envelopes = try JSONDecoder().decode([SyncEnvelope].self,
        from: JSONSerialization.data(withJSONObject: XCTUnwrap(fixture["envelopes"])))
      let store = try Bootstrap.store()
      try store.writer.write { db in
        let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())
        for envelope in envelopes {
          try envelope.validate().get()
          guard case .applied = try Apply.applyEnvelope(db, registry: registry, envelope: envelope) else {
            XCTFail("Original Apply must accept the genuine schema-v5 fixture: \(name)")
            throw NativeError.invalidRequest("original tag fixture was not applied")
          }
        }
      }
      let observed: ([String], [[String: String]]) = try store.writer.read { db in
        let before = try Int.fetchOne(db, sql: "SELECT total_changes()")
        let single = try TaskResponse.loadEnrichedTaskJSON(db, taskId: TaskId.parse(id).get())
        let bulk = try TaskResponse.loadEnrichedTasksJSON(db, taskIds: [id, id])
        XCTAssertEqual(bulk, [single, single], name)
        guard case .object(let task) = single else {
          throw NativeError.invalidRequest("original enriched task object missing")
        }
        // Exact original SwiftLorvexTaskDeserializers.stringArray public mapping:
        // absent/null enrichment means []; a wrong-typed value still refuses.
        let values: [JSONValue]
        switch task["tags"] {
        case .none, .some(.null): values = []
        case .some(.array(let array)): values = array
        default: throw NativeError.invalidRequest("original enriched tag field is not an array")
        }
        let tags: [String] = try values.map {
          guard case .string(let text) = $0 else { throw NativeError.invalidRequest("invalid original tag") }
          return text
        }
        let enrichment = try TaskEnrichment.computeEnrichments(db,
          dates: [.init(taskId: id, plannedDate: nil, dueDate: nil)], today: "2026-12-04")
        XCTAssertEqual(tags, enrichment[id]?.tags ?? [], name)
        XCTAssertEqual(tags.count, tagNames.count, name)
        XCTAssertEqual(Set(tags), Set(tagNames), "No canonical collision in the ordering fixture: \(name)")
        if name == "association_time_precedes_catalog_order" {
          XCTAssertEqual(tags, ["Third catalog", "First catalog", "Second catalog"])
        }
        if name == "equal_time_uses_original_ascii_lookup" {
          XCTAssertEqual(tags, ["Alpha", "Bravo", "Zulu"])
        }
        let rows = try Row.fetchAll(db, sql: "SELECT id, display_name, lookup_key, version FROM tags ORDER BY id")
        let authority: [[String: String]] = rows.map {
          ["id": $0["id"], "display_name": $0["display_name"], "lookup_key": $0["lookup_key"], "version": $0["version"]]
        }
        XCTAssertEqual(rows.count, tagNames.count, name)
        XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM task_tags"), tagNames.count, name)
        XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox"), 0, name)
        XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT total_changes()"), before, name)
        return (tags, authority)
      }
      if let expected = frozen[name] {
        XCTAssertEqual(expected["task_id"] as? String, id, name)
        XCTAssertEqual(expected["tags"] as? [String], observed.0, name)
        XCTAssertEqual(try XCTUnwrap(expected["canonical_tags"] as? [[String: String]]), observed.1, name)
      } else if !frozen.isEmpty { XCTFail("Missing frozen original observation: \(name)") }
      observations.append(["name": name, "task_id": id, "tags": observed.0, "canonical_tags": observed.1])
    }
    if let outputPath {
      let output: [String: Any] = ["format": "original-task-tag-order-observation-v1",
        "base_source": "422dbaeb458846053330b445173a62446c6f5ef7",
        "input_sha256": "bd799d82173986bb7785f123e28be13c4c537af980c6e0135da84d7e3bec9727",
        "authority": "Original Bootstrap/Apply/TaskResponse.loadEnrichedTaskJSON/loadEnrichedTasksJSON/TaskEnrichment",
        "public_projection": "Original LorvexHanlinHost.taskData tags", "fixtures": observations]
      try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys, .prettyPrinted])
        .write(to: URL(fileURLWithPath: outputPath), options: [.atomic])
    }
  }
}
