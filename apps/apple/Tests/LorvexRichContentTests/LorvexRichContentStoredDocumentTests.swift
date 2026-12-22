import Foundation
import HanlinPresentationKit
import HanlinRichUI
@testable import HanlinChatUI
@testable import LorvexRichContent
import XCTest

@MainActor
final class LorvexRichContentStoredDocumentTests: XCTestCase {
  func testEquivalentSetOrderingKeepsTaskAndReminderStateAndEmission() throws {
    let taskID = UUID()
    for documentID in [taskID, UUID()] {
      let coordinator = LorvexRichContentSaveCoordinator()
      let original = try document(taskID: taskID, documentID: documentID)
      let session = HanlinRichDocumentSession(document: original)
      coordinator.documentController.attach(session)
      var emitted: HanlinRichDocument?
      session.onChange = { emitted = $0 }
      session.state.set(.string("David Cohen"), for: "contact")
      let current = try XCTUnwrap(emitted)
      let (before, after) = try reorderedSetJSON(current)
      XCTAssertNotEqual(before, after, "The storage echo must have different encoded bytes.")
      let stored = try HanlinRichDocument.decodeJSON(after, expectedIdentity: current.identity)
      XCTAssertEqual(current, stored, "Only Codable Set ordering changed.")
      let state = session.state
      let revision = session.replacementRevision

      let retained = try coordinator.receiveStoredDocument(stored, current: current)

      XCTAssertTrue(session.state === state, "An equivalent echo must not remount focused controls.")
      XCTAssertEqual(session.replacementRevision, revision)
      XCTAssertEqual(retained, current)

      // Keep the emitted value itself, including its non-Codable provenance.
      // An already queued view echo cannot roll back newer input.
      session.state.set(.string("newer live input"), for: "contact")
      session.receive(retained)
      XCTAssertTrue(session.state === state)
      XCTAssertEqual(session.state.values["contact"], .string("newer live input"))
    }
  }

  func testExternalSourceAndStateChangesReplaceOnlyTheirOwnDocument() throws {
    let taskID = UUID(), reminderID = UUID()
    let coordinator = LorvexRichContentSaveCoordinator()
    var task = try document(taskID: taskID, documentID: taskID)
    var reminder = try document(taskID: taskID, documentID: reminderID)
    let taskSession = HanlinRichDocumentSession(document: task)
    let reminderSession = HanlinRichDocumentSession(document: reminder)
    coordinator.documentController.attach(taskSession)
    coordinator.documentController.attach(reminderSession)
    let originalTaskState = taskSession.state
    let originalReminderState = reminderSession.state

    var changedTask = task
    changedTask.source += "\nA real external text edit."
    changedTask.plainText += "\nA real external text edit."
    task = try coordinator.receiveStoredDocument(changedTask, current: task)
    XCTAssertEqual(task, changedTask)
    XCTAssertEqual(taskSession.document, changedTask)
    XCTAssertFalse(taskSession.state === originalTaskState)
    XCTAssertTrue(reminderSession.state === originalReminderState)

    let retainedTaskState = taskSession.state
    var changedReminder = reminder
    changedReminder.snapshot.values["contact"] = .string("Miriam")
    changedReminder = try changedReminder.updatingSnapshot(changedReminder.snapshot)
    reminder = try coordinator.receiveStoredDocument(changedReminder, current: reminder)
    XCTAssertEqual(reminder, changedReminder)
    XCTAssertEqual(reminderSession.state.values["contact"], .string("Miriam"))
    XCTAssertFalse(reminderSession.state === originalReminderState)
    XCTAssertTrue(taskSession.state === retainedTaskState)

    // Explicit Undo/reset still intentionally replaces even an equal value.
    let stateBeforeExplicitReset = taskSession.state
    let revisionBeforeExplicitReset = taskSession.replacementRevision
    try coordinator.documentController.replaceDocument(task)
    XCTAssertFalse(taskSession.state === stateBeforeExplicitReset)
    XCTAssertEqual(taskSession.replacementRevision, revisionBeforeExplicitReset + 1)
  }

  private func document(taskID: UUID, documentID: UUID) throws -> HanlinRichDocument {
    var result = try OpenUICatalogs.richDocument(
      appID: "lorvex", containerID: taskID, documentID: documentID,
      source: "Synthetic task and reminder content", plainText: "Synthetic task and reminder content",
      capabilities: ["read", "write"])
    result.snapshot.expandedActivityIDs = ["activity-one", "activity-two"]
    return result
  }

  private func reorderedSetJSON(_ document: HanlinRichDocument) throws -> (String, String) {
    var root = try XCTUnwrap(
      JSONSerialization.jsonObject(
        with:
          Data(document.encodedJSON().utf8)) as? [String: Any])
    var snapshot = try XCTUnwrap(root["snapshot"] as? [String: Any])
    let values = try XCTUnwrap(snapshot["expandedActivityIDs"] as? [String])
    XCTAssertEqual(Set(values), ["activity-one", "activity-two"])
    snapshot["expandedActivityIDs"] = values.sorted()
    root["snapshot"] = snapshot
    let before = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    snapshot["expandedActivityIDs"] = values.sorted().reversed().map { $0 }
    root["snapshot"] = snapshot
    let after = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    return (
      try XCTUnwrap(String(data: before, encoding: .utf8)),
      try XCTUnwrap(String(data: after, encoding: .utf8))
    )
  }
}
