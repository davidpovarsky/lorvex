import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexCloudNativeCore
import XCTest

final class NativeTaskTagsReadTests: XCTestCase {
  private var cloud: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  }
  private func fixtures() throws -> [[String: Any]] {
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf:
      cloud.appendingPathComponent("fixtures/task-tag-order-inputs-v1.json"))) as? [String: Any])
    return try XCTUnwrap(object["fixtures"] as? [[String: Any]])
  }
  private func rows(_ fixture: [String: Any]) throws -> [[String: Any]] {
    try XCTUnwrap(fixture["envelopes"] as? [[String: Any]])
  }
  private func request(_ rows: [[String: Any]], contract: String = NativeTaskTagsRead.commandContract)
    throws -> NativeRequest {
    let envelopes = try JSONDecoder().decode([SyncEnvelope].self, from: JSONSerialization.data(withJSONObject: rows))
    return NativeRequest(envelopes: envelopes, action: NativeTaskTagsRead.action,
      arguments: .init(id: "captured_tasks"), commandContract: contract)
  }
  private func row(_ row: [String: Any], updating payloadFields: [String: Any],
    envelopeFields: [String: Any] = [:]) throws -> [String: Any] {
    var result = row
    var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(
      try XCTUnwrap(row["payload"] as? String).utf8)) as? [String: Any])
    payload.merge(payloadFields) { _, new in new }
    result["payload"] = String(decoding: try JSONSerialization.data(withJSONObject: payload, options: .sortedKeys), as: UTF8.self)
    result.merge(envelopeFields) { _, new in new }
    return result
  }

  func testCapturedBatchesMatchTheFrozenOriginalQuery() throws {
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf:
      cloud.appendingPathComponent("fixtures/task-tag-order-observation-v1.json"))) as? [String: Any])
    let values = try XCTUnwrap(object["fixtures"] as? [[String: Any]])
    let expected = Dictionary(uniqueKeysWithValues: try values.map {
      (try XCTUnwrap($0["name"] as? String), try XCTUnwrap($0["tags"] as? [String]))
    })
    for fixture in try fixtures() {
      let response = try NativeTaskTagsRead.execute(request(rows(fixture)))
      XCTAssertEqual(response.commandContract, NativeTaskTagsRead.commandContract)
      XCTAssertEqual(response.result.status, .materialized)
      XCTAssertNil(response.result.reason)
      let task = try XCTUnwrap(response.result.tasks?.first)
      XCTAssertEqual(response.result.tasks?.count, 1)
      XCTAssertEqual(task.id, fixture["task_id"] as? String)
      XCTAssertEqual(task.sourceVersion, "1796364000000_0001_fffffffffffffffe")
      XCTAssertEqual(task.tags, expected[try XCTUnwrap(fixture["name"] as? String)])
    }
  }

  func testTagCollisionIsExplicitReconciliationInsteadOfAnInventedMapping() throws {
    var captured = try rows(XCTUnwrap(try fixtures().first { ($0["name"] as? String) == "one_tag_control" }))
    let original = try XCTUnwrap(captured.first { ($0["entity_type"] as? String) == "tag" })
    let id = "00000001-0000-4000-8000-000000000001"
    let version = "1796364000001_0002_fffffffffffffffe"
    captured.append(try row(original, updating: ["id": id, "version": version],
      envelopeFields: ["entity_id": id, "version": version]))
    let response = try NativeTaskTagsRead.execute(request(captured))
    XCTAssertEqual(response.result.status, .deferred)
    XCTAssertEqual(response.result.reason, .reconciliationRequired)
    XCTAssertNil(response.result.tasks)
  }

  func testMissingTagDependencyDoesNotPublishPartialOrder() throws {
    let fixture = try XCTUnwrap(try fixtures().first { ($0["name"] as? String) == "one_tag_control" })
    let captured = try rows(fixture).filter { ($0["entity_type"] as? String) != "tag" }
    let response = try NativeTaskTagsRead.execute(request(captured))
    XCTAssertEqual(response.result.status, .deferred)
    XCTAssertEqual(response.result.reason, .reconciliationRequired)
    XCTAssertNil(response.result.tasks)
  }

  func testNewerSchemaHasTheOriginalTypedDeferral() throws {
    var captured = try rows(XCTUnwrap(try fixtures().first { ($0["name"] as? String) == "one_tag_control" }))
    let index = try XCTUnwrap(captured.firstIndex { ($0["entity_type"] as? String) == "tag" })
    captured[index]["payload_schema_version"] = 8
    let response = try NativeTaskTagsRead.execute(request(captured))
    XCTAssertEqual(response.result.status, .deferred)
    XCTAssertEqual(response.result.reason, .schemaTooNew)
    XCTAssertNil(response.result.tasks)
  }

  func testOriginalPayloadRefusalRemainsExplicit() throws {
    var captured = try rows(XCTUnwrap(try fixtures().first { ($0["name"] as? String) == "one_tag_control" }))
    let index = try XCTUnwrap(captured.firstIndex { ($0["entity_type"] as? String) == "tag" })
    captured[index] = try row(captured[index], updating: ["display_name": 42])
    let response = try NativeTaskTagsRead.execute(request(captured))
    XCTAssertEqual(response.result.status, .refused)
    XCTAssertEqual(response.result.reason, .invalidPayload)
    XCTAssertNil(response.result.tasks)
  }

  func testContractDuplicateAndForeignEdgeRefusals() throws {
    let fixture = try XCTUnwrap(try fixtures().first { ($0["name"] as? String) == "one_tag_control" })
    let captured = try rows(fixture)
    XCTAssertThrowsError(try NativeTaskTagsRead.execute(request(captured, contract: "task_tags_read_future")))
    XCTAssertThrowsError(try NativeTaskTagsRead.execute(request(captured + [captured[0]])))
    var foreign = captured
    let index = try XCTUnwrap(foreign.firstIndex { ($0["entity_type"] as? String) == "task_tag" })
    let old = try XCTUnwrap(foreign[index]["entity_id"] as? String).split(separator: ":")
    foreign[index]["entity_id"] = "00000001-0000-4000-8000-000000000002:" + String(old[1])
    XCTAssertThrowsError(try NativeTaskTagsRead.execute(request(foreign)))
  }

  func testSQLiteFailurePropagatesInsteadOfSelectingCompatibilityOrder() throws {
    let fixture = try XCTUnwrap(try fixtures().first { ($0["name"] as? String) == "one_tag_control" })
    let request = try request(rows(fixture)), store = try Bootstrap.store()
    try store.writer.write { db in try db.execute(sql: "DROP TABLE tags") }
    XCTAssertThrowsError(try NativeTaskTagsRead.materialize(request.envelopes, in: store))
  }
}
