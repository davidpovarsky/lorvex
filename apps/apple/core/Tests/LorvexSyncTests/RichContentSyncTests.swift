import GRDB
import LorvexDomain
import XCTest
@testable import LorvexStore
@testable import LorvexSync

final class RichContentSyncTests: XCTestCase {
  private let taskID = "55555555-5555-7555-8555-555555555551"
  private let reminderID = "55555555-5555-7555-8555-555555555552"
  private let first = "1760000000100_0000_aaaaaaaaaaaaaaaa"
  private let second = "1760000000200_0000_bbbbbbbbbbbbbbbb"
  private let third = "1760000000300_0000_cccccccccccccccc"
  private let rich =
    #"{"schemaVersion":1,"source":"שלום \"source\"","plainText":"שלום","snapshot":{"values":{"checked":true}}}"#
  private let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())

  private func task(version: String, schema: UInt32, richValue: JSONValue?) throws -> SyncEnvelope {
    var fields: [String: JSONValue] = [
      "title": .string("Rich task"), "body": .string("Legacy notes"),
      "status": .string("open"),
      "created_at": .string("2026-07-20T10:00:00.000Z"),
      "updated_at": .string("2026-07-20T10:00:00.000Z"),
    ]
    fields["rich_content"] = richValue
    return try SyncTestSupport.completeEnvelope(
      entityType: .task, entityId: taskID, operation: .upsert,
      version: Hlc.parseCanonical(version), payloadSchemaVersion: schema,
      payload: canonicalizeJSON(.object(fields)), deviceId: "rich-peer")
  }

  private func reminder(version: String, schema: UInt32, richValue: JSONValue?) throws -> SyncEnvelope {
    var fields: [String: JSONValue] = [
      "task_id": .string(taskID),
      "reminder_at": .string("2026-07-21T10:00:00.000Z"),
      "created_at": .string("2026-07-20T10:00:00.000Z"),
    ]
    fields["rich_content"] = richValue
    return try SyncTestSupport.completeEnvelope(
      entityType: .taskReminder, entityId: reminderID, operation: .upsert,
      version: Hlc.parseCanonical(version), payloadSchemaVersion: schema,
      payload: canonicalizeJSON(.object(fields)), deviceId: "rich-peer")
  }

  func testNewerLegacyTaskPreservesDocumentAndExplicitNullClearsIt() throws {
    let store = try SyncTestSupport.freshStore()
    try store.writer.write { db in
      _ = try Apply.applyEnvelope(
        db, registry: registry, envelope: task(version: first, schema: 5, richValue: .string(rich)))
      let legacy = try task(version: second, schema: 4, richValue: nil)
      _ = try Apply.applyEnvelope(db, registry: registry, envelope: legacy)
      XCTAssertEqual(
        try String.fetchOne(db, sql: "SELECT rich_content FROM tasks WHERE id = ?", arguments: [taskID]), rich)
      XCTAssertEqual(
        try String.fetchOne(db, sql: "SELECT body FROM tasks WHERE id = ?", arguments: [taskID]), "Legacy notes")
      XCTAssertNotNil(try AbsencePreserveReemit.convergenceReemitTarget(db, envelope: legacy))
      let payload = try OutboxEnqueue.readEntityPayloadSnapshot(db, entityType: EntityName.task, entityId: taskID)
      guard case .object(let fields) = payload else { return XCTFail("Expected task payload") }
      XCTAssertEqual(fields["rich_content"], .string(rich))
      _ = try Apply.applyEnvelope(db, registry: registry, envelope: task(version: third, schema: 5, richValue: .null))
      XCTAssertNil(try String.fetchOne(db, sql: "SELECT rich_content FROM tasks WHERE id = ?", arguments: [taskID]))
    }
  }

  func testReminderHasIndependentDocumentAndLegacyAbsencePreservesIt() throws {
    let store = try SyncTestSupport.freshStore()
    try store.writer.write { db in
      _ = try Apply.applyEnvelope(
        db, registry: registry, envelope: task(version: first, schema: 5, richValue: .string(rich)))
      _ = try Apply.applyEnvelope(
        db, registry: registry, envelope: reminder(version: first, schema: 5, richValue: .string(rich)))
      let legacy = try reminder(version: second, schema: 4, richValue: nil)
      _ = try Apply.applyEnvelope(db, registry: registry, envelope: legacy)
      XCTAssertEqual(
        try String.fetchOne(db, sql: "SELECT rich_content FROM task_reminders WHERE id = ?", arguments: [reminderID]),
        rich)
      XCTAssertEqual(
        try String.fetchOne(db, sql: "SELECT schedule_version FROM tasks WHERE id = ?", arguments: [taskID]), first)
      XCTAssertNotNil(try AbsencePreserveReemit.convergenceReemitTarget(db, envelope: legacy))
      _ = try Apply.applyEnvelope(
        db, registry: registry, envelope: reminder(version: third, schema: 5, richValue: .null))
      XCTAssertNil(
        try String.fetchOne(db, sql: "SELECT rich_content FROM task_reminders WHERE id = ?", arguments: [reminderID]))
      XCTAssertEqual(
        try String.fetchOne(db, sql: "SELECT rich_content FROM tasks WHERE id = ?", arguments: [taskID]), rich)
    }
  }

  func testRichEditAndConcurrentLifecycleChangeKeepIndependentRegisters() throws {
    let store = try SyncTestSupport.freshStore()
    try store.writer.write { db in
      _ = try Apply.applyEnvelope(db, registry: registry, envelope: task(version: first, schema: 5, richValue: .null))
      let old = try XCTUnwrap(TaskSyncRow.load(db, id: taskID))
      var content = old
      content.richContent = rich
      content.contentVersion = third
      content.version = third
      var lifecycle = old
      lifecycle.status = "in_progress"
      lifecycle.lifecycleVersion = second
      lifecycle.version = second
      let merged = try TaskSyncRow.merged(local: content, incoming: lifecycle, preferIncomingOnEqual: false).row
      XCTAssertEqual(merged.richContent, rich)
      XCTAssertEqual(merged.status, "in_progress")
      XCTAssertEqual(merged.contentVersion, third)
      XCTAssertEqual(merged.lifecycleVersion, second)
      let reverse = try TaskSyncRow.merged(local: lifecycle, incoming: content, preferIncomingOnEqual: false).row
      XCTAssertEqual(merged, reverse)
    }
  }
}
