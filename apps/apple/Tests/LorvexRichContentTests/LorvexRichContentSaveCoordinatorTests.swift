import XCTest
import HanlinPresentationKit
import Foundation
import HanlinRichUI
@testable import LorvexRichContent

@MainActor
final class LorvexRichContentSaveCoordinatorTests: XCTestCase {
  func testNavigationWaitsForIndependentTaskAndDetachedReminderWriters() async throws {
    let taskID = UUID(), reminderID = UUID()
    let task = try OpenUICatalogs.richDocument(
      appID: "lorvex", containerID: taskID, documentID: taskID,
      source: "task content", plainText: "task content")
    let reminder = try OpenUICatalogs.richDocument(
      appID: "lorvex", containerID: taskID, documentID: reminderID,
      source: "reminder content", plainText: "reminder content")
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("Lorvex-rich-boundary-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let coordinator = LorvexRichContentSaveCoordinator()
    let started = Signal(), release = Signal()
    var written = Set<String>()
    var navigated = false
    for (key, document) in [("task", task), ("reminder", reminder)] {
      coordinator.registerWriter(key) {
        started.send()
        await release.wait()
        // Real atomic writes exercise the host callback's completion boundary;
        // canonical SQLite/action semantics remain in the adapter/UI tests.
        try Data(document.encodedJSON().utf8).write(
          to: directory.appendingPathComponent(key), options: .atomic)
        written.insert(key)
        coordinator.setWriterPending(key, false)
      }
      coordinator.setWriterPending(key, true)
    }
    // A lazily removed reminder section must not discard its queued write.
    coordinator.detachWriter("reminder")
    let navigation = coordinator.performAfterSaving(
      {
        XCTAssertEqual(written, ["task", "reminder"])
        XCTAssertFalse(coordinator.isCommitting)
        navigated = true
      }, onFailure: { XCTFail("Unexpected commit error: \($0)") })
    await started.wait()
    XCTAssertFalse(navigated)
    XCTAssertTrue(coordinator.hasPendingChanges)
    XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    release.send()
    await navigation?.value
    XCTAssertTrue(navigated)
    XCTAssertFalse(coordinator.hasPendingChanges)
    for (key, expected) in [("task", task), ("reminder", reminder)] {
      let reopened = try String(contentsOf: directory.appendingPathComponent(key), encoding: .utf8)
      XCTAssertEqual(
        try HanlinRichDocument.decodeJSON(
          reopened, expectedIdentity: expected.identity), expected)
    }
  }

  func testFailedWriteKeepsNavigationAndDraftPendingUntilRetry() async {
    let coordinator = LorvexRichContentSaveCoordinator()
    var attempts = 0
    var failures = 0
    var navigated = false
    coordinator.registerWriter("task") {
      attempts += 1
      if attempts == 1 { throw ExpectedFailure.writeRejected }
      coordinator.setWriterPending("task", false)
    }
    coordinator.setWriterPending("task", true)
    let failed = coordinator.performAfterSaving(
      { navigated = true }, onFailure: { _ in failures += 1 })
    await failed?.value
    XCTAssertFalse(navigated)
    XCTAssertEqual(failures, 1)
    XCTAssertTrue(coordinator.hasPendingChanges)
    XCTAssertFalse(coordinator.isCommitting)

    let retried = coordinator.performAfterSaving(
      { navigated = true }, onFailure: { _ in failures += 1 })
    await retried?.value
    XCTAssertTrue(navigated)
    XCTAssertEqual(attempts, 2)
    XCTAssertEqual(failures, 1)
    XCTAssertFalse(coordinator.hasPendingChanges)
  }

  func testLatestNavigationWinsAndNestedSelectionPrecedesItsCanonicalAction() async {
    let coordinator = LorvexRichContentSaveCoordinator()
    let started = Signal(), release = Signal()
    var writes = 0
    var events: [String] = []
    coordinator.registerWriter("task") {
      guard writes == 0 else { return }
      writes += 1
      started.send()
      await release.wait()
      coordinator.setWriterPending("task", false)
    }
    coordinator.setWriterPending("task", true)
    let first = coordinator.performAfterSaving(
      { events.append("superseded") }, onFailure: { XCTFail("\($0)") })
    await started.wait()
    let second = coordinator.performAfterSaving(
      {
        events.append("selected")
        let nested = coordinator.performAfterSaving(
          { events.append("nested target") }, onFailure: { XCTFail("\($0)") })
        XCTAssertNil(nested)
        events.append("canonical action")
        XCTAssertFalse(coordinator.isCommitting)
      }, onFailure: { XCTFail("\($0)") })
    // Both requests refer to the same suspended write, without a clock-based wait.
    release.send()
    await first?.value
    await second?.value
    XCTAssertEqual(writes, 1)
    XCTAssertEqual(events, ["selected", "nested target", "canonical action"])
    XCTAssertFalse(coordinator.hasPendingChanges)
  }

  func testNavigationWithoutRichContentRemainsSynchronous() {
    let coordinator = LorvexRichContentSaveCoordinator()
    var navigated = false
    let operation = coordinator.performAfterSaving(
      { navigated = true }, onFailure: { XCTFail("\($0)") })
    XCTAssertNil(operation)
    XCTAssertTrue(navigated)
  }

  private enum ExpectedFailure: Error { case writeRejected }

  @MainActor
  private final class Signal {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
      if isOpen { return }
      await withCheckedContinuation { waiters.append($0) }
    }
    func send() {
      isOpen = true
      let pending = waiters
      waiters.removeAll()
      for waiter in pending { waiter.resume() }
    }
  }
}
