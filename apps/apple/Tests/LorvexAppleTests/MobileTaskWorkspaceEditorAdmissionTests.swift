import Foundation
import LorvexCore
import Testing
@testable import LorvexMobile

/// Regression baseline: these queued callbacks are the unchanged Store calls
/// in the visual create and Matrix field sheets on bbb7cd7.
@MainActor
struct MobileTaskWorkspaceEditorAdmissionTests {
  @Test func queuedCreateCannotWriteAfterTheAccountChanges() async throws {
    let fixture = try VisualEditorDatabase()
    defer { fixture.remove() }
    let store = fixture.store
    store.taskWorkspacePreferences.accountDidChange("first")
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: "first")
    let pending = Task { @MainActor in
      do {
        _ = try await store.createPlannedTask(
          TaskCreateDraft(title: "Queued visual create", notes: "Original notes", listID: nil))
      } catch is CancellationError {}
    }
    // This actor has not yielded, so the queued save cannot enter before the
    // same synchronous account callback used by the app invalidates its scope.
    store.taskWorkspacePreferences.accountDidChange("second")
    #expect(!scope.isCurrent(in: store))
    try await pending.value

    let persisted = try await fixture.reopen().listTasks(
      status: "all", listID: nil, priority: nil, text: nil, limit: 100, offset: 0)
    #expect(persisted.tasks.isEmpty)
    #expect(store.taskCache.isEmpty)
  }

  @Test func queuedFieldSaveCannotWriteAfterTheAccountChanges() async throws {
    let fixture = try VisualEditorDatabase()
    defer { fixture.remove() }
    let store = fixture.store
    let task = try await fixture.core.createTask(
      TaskCreateDraft(title: "Original task", notes: "Keep original notes", priority: .p3))
    store.taskWorkspacePreferences.accountDidChange("first")
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: "first")
    var draft = MobileTaskEditDraft(task: task)
    draft.priority = .p1
    let pending = Task { @MainActor in
      do { try await store.saveMatrixTaskField(.priority, draft: draft) }
      catch is CancellationError {}
    }
    store.taskWorkspacePreferences.accountDidChange("second")
    #expect(!scope.isCurrent(in: store))
    try await pending.value

    let persisted = try await fixture.reopen().loadTask(id: task.id)
    #expect(persisted.priority == .p3)
    #expect(persisted.notes == "Keep original notes")
    #expect(store.taskCache.isEmpty)
  }
}

@MainActor
private struct VisualEditorDatabase {
  let path: URL
  let defaults: UserDefaults
  let defaultsName: String
  let core: SwiftLorvexCoreService
  let store: MobileStore

  init() throws {
    path = FileManager.default.temporaryDirectory
      .appending(path: "visual-editor-" + UUID().uuidString + ".sqlite")
    defaultsName = "visual-editor-" + UUID().uuidString
    defaults = UserDefaults(suiteName: defaultsName)!
    core = SwiftLorvexCoreService(databasePath: path.path, writeInitiatorDefault: "user")
    // MobileStore's original defaults use inert reminder, feedback and widget
    // providers; these tests never request notification or cloud permissions.
    store = MobileStore(core: core, defaults: defaults)
  }

  func reopen() -> SwiftLorvexCoreService {
    SwiftLorvexCoreService(databasePath: path.path, writeInitiatorDefault: "user")
  }

  func remove() {
    defaults.removePersistentDomain(forName: defaultsName)
    for suffix in ["", "-wal", "-shm"] {
      try? FileManager.default.removeItem(atPath: path.path + suffix)
    }
  }
}
