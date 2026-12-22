import Foundation
import LorvexCore
import Testing
@testable import LorvexMobile

/// Queued visual editor callbacks use the same admission fence as the host,
/// then dispatch to the original MobileStore and temporary SQLite database.
@MainActor
struct MobileTaskWorkspaceEditorAdmissionTests {
  @Test func queuedCreateCannotWriteAfterTheAccountChanges() async throws {
    let fixture = try VisualEditorDatabase()
    defer { fixture.remove() }
    let store = fixture.store
    store.taskWorkspacePreferences.accountDidChange("first")
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: "first")
    let admission = fixture.admission(for: scope)
    let pending = Task { @MainActor in
      do {
        _ = try await admission.perform(in: store) {
          try await store.createPlannedTask(
            TaskCreateDraft(title: "Queued visual create", notes: "Original notes", listID: nil))
        }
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
    let admission = fixture.admission(for: scope)
    var draft = MobileTaskEditDraft(task: task)
    draft.priority = .p1
    let pending = Task { @MainActor in
      do {
        try await admission.perform(in: store) {
          try await store.saveMatrixTaskField(.priority, draft: draft)
        }
      } catch is CancellationError {}
    }
    store.taskWorkspacePreferences.accountDidChange("second")
    #expect(!scope.isCurrent(in: store))
    try await pending.value

    let persisted = try await fixture.reopen().loadTask(id: task.id)
    #expect(persisted.priority == .p3)
    #expect(persisted.notes == "Keep original notes")
    #expect(store.taskCache.isEmpty)
  }
  @Test func returningToTheSameAccountCannotReviveAQueuedEditor() async throws {
    let fixture = try VisualEditorDatabase()
    defer { fixture.remove() }
    let store = fixture.store
    let task = try await fixture.core.createTask(
      TaskCreateDraft(title: "Account ABA", notes: "Keep", priority: .p3))
    store.taskWorkspacePreferences.accountDidChange("first")
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: "first")
    let admission = fixture.admission(for: scope)
    var draft = MobileTaskEditDraft(task: task)
    draft.priority = .p1
    let pending = Task { @MainActor in
      do {
        try await admission.perform(in: store) {
          _ = try await store.createPlannedTask(TaskCreateDraft(title: "Obsolete create"))
          try await store.saveMatrixTaskField(.priority, draft: draft)
        }
      } catch is CancellationError {}
    }
    store.taskWorkspacePreferences.accountDidChange("second")
    store.taskWorkspacePreferences.accountDidChange("first")
    #expect(!scope.isCurrent(in: store))
    try await pending.value
    let reopened = fixture.reopen()
    #expect(try await reopened.loadTask(id: task.id).priority == .p3)
    #expect(
      try await reopened.listTasks(
        status: "all", listID: nil, priority: nil, text: nil, limit: 100, offset: 0
      ).totalMatching == 1)
    #expect(store.taskCache.isEmpty)
  }

  @Test func replacementAndScopeChangesRevokeQueuedSavesWithoutRevokingTheNewEditor() async throws {
    let fixture = try VisualEditorDatabase()
    defer { fixture.remove() }
    let store = fixture.store
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: nil)
    let original = fixture.admission(for: scope)
    let pending = Task { @MainActor in
      do {
        _ = try await original.perform(in: store) {
          try await store.createPlannedTask(TaskCreateDraft(title: "Replaced editor"))
        }
      } catch is CancellationError {}
    }
    let replacement = fixture.admission(for: scope, replacing: original)
    #expect(replacement.id != original.id)
    #expect(!original.isCurrent(in: store))
    try await pending.value
    // A late onDisappear for the old sheet revokes only its own token.
    original.invalidate()
    #expect(replacement.isCurrent(in: store))

    let changed = MobileTaskWorkspaceReadScope(store: store, accountID: nil, rootTaskID: "other-root")
    fixture.loadState.select(changed)
    do {
      _ = try await replacement.perform(in: store) {
        try await store.createPlannedTask(TaskCreateDraft(title: "Wrong root"))
      }
      Issue.record("The previous root must not admit a write")
    } catch is CancellationError {}
    #expect(
      try await fixture.reopen().listTasks(
        status: "all", listID: nil, priority: nil, text: nil, limit: 100, offset: 0
      ).tasks.isEmpty)

    let current = fixture.admission(for: changed, replacing: replacement)
    current.invalidate()
    do {
      _ = try await current.perform(in: store) {
        try await store.createPlannedTask(TaskCreateDraft(title: "Dismissed editor"))
      }
      Issue.record("A dismissed editor must not admit a write")
    } catch is CancellationError {}
    #expect(
      try await fixture.reopen().listTasks(
        status: "all", listID: nil, priority: nil, text: nil, limit: 100, offset: 0
      ).tasks.isEmpty)
  }

  @Test func cancelledAndReentrantSavesCannotDuplicateTheCanonicalWrite() async throws {
    let fixture = try VisualEditorDatabase()
    defer { fixture.remove() }
    let store = fixture.store
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: nil)
    let admission = fixture.admission(for: scope)
    let cancelled = Task { @MainActor in
      do {
        _ = try await admission.perform(in: store) {
          try await store.createPlannedTask(TaskCreateDraft(title: "Cancelled create"))
        }
      } catch is CancellationError {}
    }
    cancelled.cancel()
    try await cancelled.value
    #expect(
      try await fixture.reopen().listTasks(
        status: "all", listID: nil, priority: nil, text: nil, limit: 100, offset: 0
      ).tasks.isEmpty)

    let saved = try await admission.perform(in: store) {
      do {
        _ = try await admission.perform(in: store) {
          try await store.createPlannedTask(TaskCreateDraft(title: "Duplicate create"))
        }
        Issue.record("An editor cannot dispatch a second save while one is in flight")
      } catch is CancellationError {}
      return try await store.createPlannedTask(TaskCreateDraft(title: "One admitted create"))
    }
    let persisted = try await fixture.reopen().listTasks(
      status: "all", listID: nil, priority: nil, text: nil, limit: 100, offset: 0)
    #expect(persisted.tasks.map(\.id) == [saved.id])
    #expect(persisted.tasks.first?.title == "One admitted create")
  }

  @Test func validCreateAndFieldEditsPersistAndRealErrorsRemainRetryable() async throws {
    let fixture = try VisualEditorDatabase()
    defer { fixture.remove() }
    let store = fixture.store
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: nil)
    let create = fixture.admission(for: scope)
    do {
      _ = try await create.perform(in: store) {
        try await store.createPlannedTask(TaskCreateDraft(title: ""))
      }
      Issue.record("The original validation error must remain visible to the caller")
    } catch is CancellationError {
      Issue.record("A real validation failure must not be replaced with cancellation")
    } catch {
      #expect(create.isCurrent(in: store))
    }
    let saved = try await create.perform(in: store) {
      try await store.createPlannedTask(
        TaskCreateDraft(title: "Live visual task", notes: "Original notes", priority: .p3))
    }
    let field = fixture.admission(for: scope, replacing: create)
    var draft = MobileTaskEditDraft(task: saved)
    draft.priority = .p1
    try await field.perform(in: store) {
      try await store.saveMatrixTaskField(.priority, draft: draft)
    }
    // An unchanged field draft remains the original Store's no-op, including
    // when another writer updated that priority after the sheet opened.
    let unchanged = MobileTaskEditDraft(task: saved)
    try await field.perform(in: store) {
      try await store.saveMatrixTaskField(.priority, draft: unchanged)
    }
    let persisted = try await fixture.reopen().loadTask(id: saved.id)
    #expect(persisted.title == "Live visual task")
    #expect(persisted.notes == "Original notes")
    #expect(persisted.priority == .p1)
    #expect(store.taskCache[saved.id]?.priority == .p1)
    #expect(
      try await fixture.reopen().listTasks(
        status: "all", listID: nil, priority: nil, text: nil, limit: 100, offset: 0
      ).totalMatching == 1)
  }

}

@MainActor
private struct VisualEditorDatabase {
  let path: URL
  let defaults: UserDefaults
  let defaultsName: String
  let core: SwiftLorvexCoreService
  let store: MobileStore
  let loadState = MobileTaskWorkspaceLoadState()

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

  func admission(
    for scope: MobileTaskWorkspaceReadScope,
    replacing previous: MobileTaskWorkspaceEditorAdmission? = nil
  ) -> MobileTaskWorkspaceEditorAdmission {
    loadState.select(scope)
    return MobileTaskWorkspaceEditorAdmission(
      scope: scope, replacing: previous, isActiveScope: { loadState.isActive(scope) })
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
