import Foundation
import XCTest
import HanlinPresentationKit
import HanlinRichUI
import LorvexCore
@testable import LorvexRichContent

@MainActor
final class LorvexRichDocumentAdapterTests: XCTestCase {
  func testOriginalTemplatesSaveReopenAndExplicitResetPreservesLegacyNotes() async throws {
    let core = try SwiftLorvexCoreService.inMemory()
    let task = try await core.createTask(title: "Rich body", notes: "Original legacy notes")
    var document = try LorvexRichDocumentAdapter.document(
      taskID: task.id, storedJSON: nil, legacyText: task.notes)
    document = try HanlinRichDocumentAuthoring.appending(
      .checklist, input: .init(title: "שלבים", content: "ראשון\nשני"), to: document)
    document.snapshot.values["$answer"] = .string("Saved value")
    _ = try await LorvexRichDocumentAdapter.save(
      core: core, taskID: task.id, encodedJSON: document.encodedJSON())
    let reopened = try await core.loadTask(id: task.id)
    let decoded = try HanlinRichDocument.decodeJSON(
      XCTUnwrap(reopened.richContent), expectedIdentity: LorvexRichDocumentAdapter.identity(taskID: task.id))
    XCTAssertEqual(decoded.snapshot.values["$answer"], .string("Saved value"))
    XCTAssertGreaterThan(decoded.parts.count, 1)
    XCTAssertEqual(reopened.notes, task.notes)

    let retained = try await LorvexRichDocumentAdapter.setSource(
      core: core, taskID: task.id, source: document.source, plainText: document.plainText)
    XCTAssertEqual(try HanlinRichDocument.decodeJSON(XCTUnwrap(retained.richContent)).snapshot.values["$answer"],
                   .string("Saved value"))
    let reset = try await LorvexRichDocumentAdapter.setSource(
      core: core, taskID: task.id, source: document.source, plainText: document.plainText, resetState: true)
    XCTAssertTrue(try HanlinRichDocument.decodeJSON(XCTUnwrap(reset.richContent)).snapshot.values.isEmpty)
    XCTAssertEqual(reset.notes, task.notes)
  }

  func testCopyUsesOriginalSDKReidentityAndActionCannotTargetAnotherTask() throws {
    let task = UUID().uuidString, clone = UUID().uuidString, reminder = UUID().uuidString
    let original = try LorvexRichDocumentAdapter.document(taskID: task, storedJSON: nil)
    let copied = try LorvexRichDocumentAdapter.document(
      taskID: clone, storedJSON: original.encodedJSON())
    XCTAssertEqual(copied.identity, try LorvexRichDocumentAdapter.identity(taskID: clone))
    XCTAssertEqual(copied.source, original.source)
    let action = PresentationAction(
      identity: try LorvexRichDocumentAdapter.identity(taskID: task, reminderID: reminder),
      partID: "test", name: "action",
      parameters: ["event": .object([
        "type": .string("continue_conversation"),
        "params": .object(["context": .object(["hanlinDocumentAction": .string("complete_task")])]),
      ])])
    XCTAssertEqual(try LorvexRichDocumentAdapter.actionID(action, taskID: task, reminderID: reminder), "complete_task")
    XCTAssertThrowsError(try LorvexRichDocumentAdapter.actionID(action, taskID: clone, reminderID: reminder))
    XCTAssertThrowsError(try LorvexRichDocumentAdapter.actionID(action, taskID: task, reminderID: nil))
  }

  func testTaskAndReminderActionsUseCanonicalMutations() async throws {
    let core = try SwiftLorvexCoreService.inMemory()
    let task = try await core.createTask(title: "Actions", notes: "Retained")
    let updated = try await core.addTaskReminder(
      taskID: task.id, reminderAt: "2099-07-20T10:00:00.000Z")
    let reminder = try XCTUnwrap(updated.reminders.first)
    let withContent = try await LorvexRichDocumentAdapter.setSource(
      core: core, taskID: task.id, reminderID: reminder.id,
      source: "**Reminder instructions**", plainText: "Reminder instructions")
    let rich = withContent.reminders.first?.richContent
    let postponed = try await LorvexRichDocumentAdapter.performCanonical(
      "reminder_later_15", core: core, taskID: task.id, reminderID: reminder.id)
    XCTAssertEqual(postponed.reminders.first?.id, reminder.id)
    XCTAssertEqual(postponed.reminders.first?.richContent, rich)
    let complete = try await LorvexRichDocumentAdapter.performCanonical(
      "complete_task", core: core, taskID: task.id, reminderID: nil)
    XCTAssertEqual(complete.status, .completed)
    let reopened = try await LorvexRichDocumentAdapter.performCanonical(
      "reopen_task", core: core, taskID: task.id, reminderID: nil)
    XCTAssertEqual(reopened.status, .open)
    XCTAssertEqual(reopened.notes, task.notes)
  }
}
