import GRDB
import LorvexDomain
import XCTest
@testable import LorvexStore
@testable import LorvexWorkflow

final class RichContentLifecycleTests: XCTestCase {
  func testRecurrenceSuccessorPreservesRichDocumentAndLegacyBody() throws {
    let store = try WorkflowTestSupport.freshStore()
    let rich =
      #"{"schemaVersion":1,"source":"Checklist","plainText":"Checklist","snapshot":{"values":{"checked":true}}}"#
    try store.writer.write { db in
      _ = try TaskRepo.Write.createTask(
        db,
        params: TaskCreateParams(
          id: "recurring-rich", title: "Recurring", status: "open",
          version: "0000000000000_0000_0000000000000000", now: "2026-07-20T10:00:00.000Z",
          body: "Legacy", richContent: rich, dueDate: "2026-07-20",
          recurrence: #"{"FREQ":"DAILY","INTERVAL":1}"#,
          recurrenceGroupId: "rich-series", canonicalOccurrenceDate: "2026-07-20"))
      let result = try LifecycleTransitions.applyCompletionTransition(
        db, taskId: TaskId(trusted: "recurring-rich"), now: "2026-07-20T12:00:00.000Z",
        reminderVersion: "0000000000001_0000_0000000000000001")
      let successor = try XCTUnwrap(result.spawnedSuccessorId)
      XCTAssertEqual(
        try String.fetchOne(db, sql: "SELECT rich_content FROM tasks WHERE id = ?", arguments: [successor]), rich)
      XCTAssertEqual(
        try String.fetchOne(db, sql: "SELECT body FROM tasks WHERE id = ?", arguments: [successor]), "Legacy")
      XCTAssertEqual(
        successor, TaskRecurrenceSuccessorID.make(parentTaskId: "recurring-rich", recurrenceGroupId: "rich-series"))
    }
  }
}
