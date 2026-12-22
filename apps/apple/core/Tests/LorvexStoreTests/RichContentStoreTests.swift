import Foundation
import GRDB
import LorvexDomain
import XCTest
@testable import LorvexStore

final class RichContentStoreTests: XCTestCase {
  private let first = "1760000000100_0000_aaaaaaaaaaaaaaaa"
  private let next = "1760000000200_0000_bbbbbbbbbbbbbbbb"
  private let now = "2026-07-20T10:00:00.000Z"
  private let rich =
    #"{"schemaVersion":1,"source":"שלום \"source\"","plainText":"שלום","snapshot":{"values":{"checked":true}}}"#

  func testDocumentOnlyEditAdvancesContentAndDuplicateRetainsExactState() throws {
    let store = try TestSupport.freshStore()
    try store.writer.write { db in
      _ = try TaskRepo.Write.createTask(
        db,
        params: TaskCreateParams(
          id: "rich-task", title: "Rich", status: "open", version: first, now: now,
          body: "Original legacy notes"))
      _ = try TaskRepo.Write.applyTaskUpdate(
        db,
        patch: TaskUpdatePatch(
          taskId: "rich-task", version: next, now: now, richContent: .set(rich)))
      let source = try XCTUnwrap(TaskRepo.Read.getTask(db, taskId: TaskId(trusted: "rich-task")))
      XCTAssertEqual(source.core.body, "Original legacy notes")
      XCTAssertEqual(JSONValue.parse(try XCTUnwrap(source.core.richContent)), JSONValue.parse(rich))
      XCTAssertEqual(source.core.contentVersion, next)
      XCTAssertEqual(source.scheduling.scheduleVersion, first)
      XCTAssertEqual(source.lifecycle.lifecycleVersion, first)
      let clone = try TaskRepo.Write.duplicateTask(
        db, source: source, newId: "rich-clone", newTitle: "Clone",
        recurrenceGroupId: nil, canonicalOccurrenceDate: nil, version: next, now: now)
      XCTAssertEqual(clone.core.richContent, source.core.richContent)
      XCTAssertEqual(clone.core.body, source.core.body)
    }
  }

  func testOversizedUpdateRollsBackRowAndAnyEarlierWorkInTransaction() throws {
    let store = try TestSupport.freshStore()
    try store.writer.write { db in
      _ = try TaskRepo.Write.createTask(
        db,
        params: TaskCreateParams(
          id: "rich-task", title: "Rich", status: "open", version: first, now: now,
          body: String(repeating: "n", count: 120_000), aiNotes: String(repeating: "a", count: 79_999)))
    }
    XCTAssertThrowsError(
      try store.writer.write { db in
        // The actual public write funnel is a transaction. A failure after an
        // earlier mutation must leave no partial notes or delivery state behind.
        try db.execute(sql: "UPDATE tasks SET title = 'Uncommitted' WHERE id = 'rich-task'")
        _ = try TaskRepo.Write.applyTaskUpdate(
          db,
          patch: TaskUpdatePatch(
            taskId: "rich-task", version: next, now: now, richContent: .set(rich)))
      })
    try store.writer.read { db in
      let row = try XCTUnwrap(
        Row.fetchOne(db, sql: "SELECT title, rich_content, version FROM tasks WHERE id = 'rich-task'"))
      XCTAssertEqual(row["title"] as String, "Rich")
      XCTAssertNil(row["rich_content"] as String?)
      XCTAssertEqual(row["version"] as String, first)
      XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox"), 0)
    }
  }

  func testSearchIncludesHumanRichTextAlongsideLegacyFTSHitsAndExcludesDSL() throws {
    let store = try TestSupport.freshStore()
    try store.writer.write { db in
      let document = try canonicalizeJSON(
        .object([
          "schemaVersion": .int(1), "source": .string("runtimeOnlyZZ"),
          "plainText": .string("quartz שלום"), "snapshot": .object([:]),
        ]))
      _ = try TaskRepo.Write.createTask(
        db,
        params: TaskCreateParams(
          id: "rich-search", title: "Project", status: "open", version: first, now: now,
          body: "legacy", richContent: document))
      _ = try TaskRepo.Write.createTask(
        db,
        params: TaskCreateParams(
          id: "plain-search", title: "quartz", status: "open", version: first, now: now))
      func search(_ query: String) throws -> TaskRepo.Search.Result {
        try TaskRepo.Search.searchTasksWithFallback(
          db, predicate: SearchPredicate(query: query), page: .default)
      }
      XCTAssertEqual(Set(try search("quartz").rows.map(\.core.id)), ["rich-search", "plain-search"])
      XCTAssertEqual(try search("Project quartz").rows.map(\.core.id), ["rich-search"])
      XCTAssertEqual(try search("שלום").rows.map(\.core.id), ["rich-search"])
      XCTAssertTrue(try search("runtimeOnlyZZ").rows.isEmpty)
    }
  }

  func testUpgradePromotesOldClientShadowWithoutChangingNotesOrClock() throws {
    let migrations = try TestSupport.loadSchemaMigrations()
    let store = try LorvexStore.openInMemory(
      schemaSQL: TestSupport.loadSchemaSQL(), migrations: migrations.filter { $0.version < 7 })
    let migration = try XCTUnwrap(migrations.first { $0.version == 7 })
    try store.writer.write { db in
      try db.execute(
        sql: "INSERT INTO tasks (id,title,body,version,created_at,updated_at) VALUES ('old','Legacy','keep',?,?,?)",
        arguments: [first, now, now])
      try db.execute(
        sql: "INSERT INTO task_reminders (id,task_id,reminder_at,version,created_at) VALUES ('reminder','old',?,?,?)",
        arguments: [now, first, now])
      let shadow = try canonicalizeJSON(.object(["rich_content": .string(rich), "future_field": .string("keep")]))
      for (kind, id) in [("task", "old"), ("task_reminder", "reminder")] {
        try db.execute(
          sql:
            "INSERT INTO sync_payload_shadow (entity_type,entity_id,base_version,payload_schema_version,raw_payload_json,source_device_id,updated_at) VALUES (?,?,?,5,?,'old-client',?)",
          arguments: [kind, id, first, shadow, now])
      }
      try db.execute(sql: migration.sql)
      XCTAssertEqual(try String.fetchOne(db, sql: "SELECT rich_content FROM tasks WHERE id = 'old'"), rich)
      XCTAssertEqual(
        try String.fetchOne(db, sql: "SELECT rich_content FROM task_reminders WHERE id = 'reminder'"), rich)
      XCTAssertEqual(try String.fetchOne(db, sql: "SELECT body FROM tasks WHERE id = 'old'"), "keep")
      XCTAssertEqual(try String.fetchOne(db, sql: "SELECT version FROM tasks WHERE id = 'old'"), first)
      XCTAssertEqual(
        try String.fetchOne(db, sql: "SELECT raw_payload_json FROM sync_payload_shadow WHERE entity_type = 'task'"),
        shadow)
    }
  }
}
