import Foundation
import GRDB
import LorvexDomain
import XCTest
@testable import LorvexCore

final class RichContentServiceTests: XCTestCase {
  private func document(_ text: String, version: Int64 = 1) throws -> String {
    try canonicalizeJSON(
      .object([
        "schemaVersion": .int(version), "source": .string("source \(text)"),
        "plainText": .string(text),
        "snapshot": .object(["values": .object(["answer": .string("שלום"), "checked": .bool(true)])]),
      ]))
  }

  private func fixture() async throws -> (SwiftLorvexCoreService, LorvexTask, TaskReminder) {
    let core = try SwiftLorvexCoreService.inMemory()
    let task = try await core.createTask(title: "Rich task", notes: "Original notes\nשלום")
    let updated = try await core.addTaskReminder(
      taskID: task.id, reminderAt: "2099-07-20T10:00:00.000Z")
    return (core, updated, try XCTUnwrap(updated.reminders.first))
  }

  func testTaskAndReminderPersistIndependentlyAndKeepLegacyNotes() async throws {
    let (core, task, reminder) = try await fixture()
    let taskDoc = try document("Task body")
    let reminderDoc = try document("Reminder body")
    _ = try await core.setTaskRichContent(taskID: task.id, richContent: taskDoc)
    _ = try await core.setTaskReminderRichContent(
      taskID: task.id, reminderID: reminder.id, richContent: reminderDoc)
    let reopened = try await core.loadTask(id: task.id)
    XCTAssertEqual(reopened.notes, task.notes)
    XCTAssertEqual(reopened.richContent, taskDoc)
    XCTAssertEqual(reopened.reminders.first?.richContent, reminderDoc)
    XCTAssertEqual(reopened.contentPlainText, "Task body")

    _ = try await core.setTaskReminderRichContent(
      taskID: task.id, reminderID: reminder.id, richContent: nil)
    let cleared = try await core.loadTask(id: task.id)
    XCTAssertNil(cleared.reminders.first?.richContent)
    XCTAssertEqual(cleared.richContent, taskDoc)
    XCTAssertEqual(cleared.notes, task.notes)
  }

  func testReminderRescheduleKeepsDocumentAndChecksParentOwnership() async throws {
    let (core, task, reminder) = try await fixture()
    let raw = try document("Keep this form")
    _ = try await core.setTaskReminderRichContent(
      taskID: task.id, reminderID: reminder.id, richContent: raw)
    let changed = try await core.rescheduleTaskReminder(
      taskID: task.id, reminderID: reminder.id, reminderAt: "2099-07-21T11:00:00Z")
    let loaded = try XCTUnwrap(changed.reminders.first)
    XCTAssertEqual(loaded.id, reminder.id)
    XCTAssertEqual(loaded.richContent, raw)
    XCTAssertEqual(loaded.reminderAt, "2099-07-21T11:00:00.000Z")
    let other = try await core.createTask(title: "Other", notes: "")
    do {
      _ = try await core.setTaskReminderRichContent(
        taskID: other.id, reminderID: reminder.id, richContent: nil)
      XCTFail("Another task must not write this reminder")
    } catch {}
    let retained = try await core.loadTask(id: task.id)
    XCTAssertEqual(retained.reminders.first?.richContent, raw)
  }

  func testNotificationPreviewUsesHumanFallbackOnlyWithExistingOptIn() async throws {
    let (core, task, reminder) = try await fixture()
    _ = try await core.setTaskRichContent(taskID: task.id, richContent: document("Task fallback"))
    let updated = try await core.setTaskReminderRichContent(
      taskID: task.id, reminderID: reminder.id, richContent: document("Reminder fallback"))
    let current = try XCTUnwrap(updated.reminders.first)
    XCTAssertEqual(
      ScheduledTaskReminder(task: updated, reminder: current, fallbackBody: "Private")?.body,
      "Private")
    XCTAssertEqual(
      ScheduledTaskReminder(task: updated, reminder: current, includeNotes: true)?.body,
      "Reminder fallback")
  }

  func testJSONAndZipBackupsRetainBothDocumentsThroughImmutableV1Shadow() async throws {
    let (core, task, reminder) = try await fixture()
    let taskDoc = try document("Task form")
    let reminderDoc = try document("Reminder table")
    _ = try await core.setTaskRichContent(taskID: task.id, richContent: taskDoc)
    _ = try await core.setTaskReminderRichContent(
      taskID: task.id, reminderID: reminder.id, richContent: reminderDoc)
    let json = try await core.exportData(entities: [], format: "json")
    let zip = try await core.exportDataZip(
      entities: [], generatedAt: "2026-11-29T10:00:00.000Z", appVersion: "rich-content-test")
    for data in [Data(json.utf8), zip] {
      let payload = try LorvexDataImporter.decode(data)
      let target = try SwiftLorvexCoreService.inMemory()
      let summary = await LorvexDataImporter.apply(
        plan: LorvexDataImporter.plan(for: payload), payload: payload, using: target)
      XCTAssertTrue(summary.issues.isEmpty, "\(summary.issues)")
      let restored = try await target.loadTask(id: task.id)
      XCTAssertEqual(restored.richContent, taskDoc)
      XCTAssertEqual(restored.reminders.first?.richContent, reminderDoc)
      XCTAssertEqual(restored.notes, task.notes)
    }
  }

  func testFutureDocumentSurvivesNativeBackupWithoutBeingEditedOrDowngraded() async throws {
    let (core, task, _) = try await fixture()
    let future = try document("Future renderer", version: 2)
    try core.write { db in
      try db.execute(sql: "UPDATE tasks SET rich_content = ? WHERE id = ?", arguments: [future, task.id])
    }
    let bundle = try await core.loadTaskExportBundleForDataExport()
    let target = try SwiftLorvexCoreService.inMemory()
    _ = try await target.importNativeTaskGraphIfFresh(bundle.nativeGraph)
    let restored = try await target.loadTask(id: task.id)
    XCTAssertEqual(restored.richContent, future)
    XCTAssertEqual(restored.notes, task.notes)
  }
}
