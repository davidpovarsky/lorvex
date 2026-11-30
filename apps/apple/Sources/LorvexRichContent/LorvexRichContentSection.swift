import SwiftUI
import Foundation
import HanlinChatUI
import HanlinPresentationKit
import LorvexCore

/// Inline content of one actual task/reminder. This thin host adapter supplies
/// live record fields and durable writes to the original Hanlin renderer/editor.
@MainActor
public struct LorvexRichContentSection: View {
  private let task: LorvexTask
  private let reminder: TaskReminder?
  private let editable: Bool
  private let timeZone: TimeZone
  private let save: @MainActor (String?) async throws -> Void
  private let perform: @MainActor (String) async throws -> Void
  @Environment(\.openURL) private var openURL
  @Environment(\.lorvexRichContentSaveCoordinator) private var inheritedSaveCoordinator
  @State private var localSaveCoordinator = LorvexRichContentSaveCoordinator()
  @State private var writerID = UUID()
  @State private var editorController = HanlinRichDocumentController()
  @State private var document: HanlinRichDocument?
  @State private var pending: HanlinRichDocument?
  @State private var saveTask: Task<Void, Never>?
  @State private var error: String?
  @State private var isEditing = false
  @State private var editorDocument: HanlinRichDocument?
  @State private var editorError: String?
  @State private var isSavingEditor = false
  @State private var confirmsClear = false

  public init(
    task: LorvexTask, reminder: TaskReminder? = nil, editable: Bool = true,
    timeZone: TimeZone = .autoupdatingCurrent,
    save: @escaping @MainActor (String?) async throws -> Void,
    perform: @escaping @MainActor (String) async throws -> Void
  ) {
    self.task = task; self.reminder = reminder; self.editable = editable
    self.save = save; self.perform = perform; self.timeZone = timeZone
  }

  private var storedJSON: String? { reminder?.richContent ?? (reminder == nil ? task.richContent : nil) }
  private var legacyText: String { reminder == nil ? task.notes : "" }
  private var identityKey: String { reminder?.id ?? task.id }
  private var hasContent: Bool { storedJSON != nil || pending != nil }
  private var saveCoordinator: LorvexRichContentSaveCoordinator {
    inheritedSaveCoordinator ?? localSaveCoordinator
  }
  private var writerKey: String {
    let record = reminder.map { "reminder/\(task.id)/\($0.id)" } ?? "task/\(task.id)"
    return "\(record)/\(writerID)"
  }
  private var runtimeIsPending: Bool {
    saveCoordinator.documentController.hasPendingChanges
  }
  private var actionDescriptors: [HanlinRichDocumentAction] {
    LorvexRichDocumentAdapter.actions(reminderID: reminder?.id)
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      contentHeader
      if hasContent {
        liveFields
        if let document {
          HanlinRichDocumentView(
            document: document, controller: saveCoordinator.documentController,
            onChange: enqueue, perform: performAction)
            .disabled(!editable || saveCoordinator.isCommitting)
        } else if let fallback = fallbackText, !fallback.isEmpty {
          Text(fallback).textSelection(.enabled)
        }
      } else {
        Text(copy("Add text, checklists, cards, tables, charts or forms to this item."))
          .font(.callout).foregroundStyle(.secondary)
      }
      if let error {
        Label(error, systemImage: "exclamationmark.circle")
          .font(.callout).foregroundStyle(.red)
          .accessibilityIdentifier("lorvex-rich-save-error")
        if pending != nil {
          Button(copy("Retry save")) { startSaving() }
            .accessibilityIdentifier("lorvex-rich-retry")
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    // Keep the panel identity separate from each original interactive control.
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier(reminder == nil ? "task.richContent" : "reminder.richContent")
    .onAppear {
      saveCoordinator.registerWriter(writerKey, drain: drainHostWrites)
      traceFocus("appear")
      receiveStoredContent()
    }
    .onDisappear {
      traceFocus("disappear")
      saveCoordinator.detachWriter(writerKey)
    }
    .onChange(of: runtimeIsPending) { _, _ in traceFocus("runtime.pending") }
    .onChange(of: saveCoordinator.isCommitting) { _, _ in traceFocus("coordinator.committing") }
    .onChange(of: storedJSON) { _, _ in
      traceFocus("stored.changed")
      if saveTask == nil && pending == nil && !isEditing && !runtimeIsPending { receiveStoredContent() }
    }
    // A peer update deferred during local typing/save must be reconsidered
    // once that work settles, even if its encoded value has not changed again.
    .onChange(of: saveTask == nil && pending == nil && !runtimeIsPending && !isEditing) { _, settled in
      traceFocus(settled ? "settled" : "unsettled")
      if settled { receiveStoredContent() }
    }
    .onChange(of: identityKey) { _, _ in receiveStoredContent() }
    .sheet(isPresented: $isEditing) { editor }
    .confirmationDialog(copy("Confirm removing rich content"), isPresented: $confirmsClear) {
      Button(copy("Remove rich content"), role: .destructive) {
        Task {
          do {
            try await saveCoordinator.commitPendingChanges()
            try await save(nil)
            pending = nil; document = nil; error = nil
          } catch { self.error = error.localizedDescription }
        }
      }
    } message: {
      Text(copy("The original notes will remain."))
    }
  }

  /// Explicit rows keep titles visible in a List at compact widths. Adaptive
  /// Label/ideal-size fitting can otherwise collapse these labels to glyphs.
  private var contentHeader: some View {
    VStack(alignment: .leading, spacing: 4) {
      headerSummary
      headerActions
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var headerSummary: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: "doc.richtext")
        .accessibilityHidden(true)
      Text(copy(reminder == nil ? "Task content" : "Reminder content"))
        .font(.headline)
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(1)
      Spacer(minLength: 8)
      if saveTask != nil || runtimeIsPending || saveCoordinator.isCommitting {
        ProgressView().controlSize(.small)
      } else if hasContent && pending == nil && error == nil && !saveCoordinator.hasPendingChanges {
        Text(copy("Saved")).font(.caption).foregroundStyle(.secondary)
          .fixedSize()
          .accessibilityIdentifier("lorvex-rich-saved-\(identityKey)")
      }
    }
    // A save progress transition must not change the input's vertical position.
    .frame(minHeight: 24)
  }

  @ViewBuilder private var headerActions: some View {
    if editable {
      HStack(spacing: 12) {
        Button { beginEditing() } label: {
          HStack(spacing: 8) {
            Image(systemName: hasContent ? "pencil" : "plus.circle")
              .accessibilityHidden(true)
            Text(copy(hasContent ? "Edit content" : "Add rich content"))
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(minHeight: 44)
        }
        .buttonStyle(.borderless)
        .disabled(saveTask != nil || runtimeIsPending || saveCoordinator.isCommitting || (storedJSON != nil && document == nil))
        .accessibilityIdentifier(reminder == nil
          ? "task.richContent.edit" : "reminder.richContent.edit.\(identityKey)")
        Spacer(minLength: 8)
        if hasContent {
          Menu {
            Button(copy("Remove rich content"), role: .destructive) { confirmsClear = true }
          } label: {
            Image(systemName: "ellipsis.circle")
              .frame(minWidth: 44, minHeight: 44)
              .accessibilityLabel(copy("More"))
          }
          .buttonStyle(.borderless)
          .disabled(saveTask != nil || runtimeIsPending || saveCoordinator.isCommitting)
        }
      }
    }
  }

  /// Actual current task state, never a value copied into a form snapshot.
  private var liveFields: some View {
    HStack(spacing: 12) {
      Label(statusTitle, systemImage: task.status.statusSymbolName)
        .foregroundStyle(task.status.statusTint)
      Text(task.priority.rawValue)
        .foregroundStyle(task.priority.priorityTint)
      if let reminder {
        Text(reminder.displaySummary(timeZone: timeZone))
          .lineLimit(2)
      }
    }
    .font(.caption)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("lorvex-rich-live-fields")
  }

  private var statusTitle: String {
    switch task.status {
    case .open: copy("Open")
    case .inProgress: copy("In progress")
    case .completed: copy("Completed")
    case .cancelled: copy("Cancelled")
    case .someday: copy("Someday")
    }
  }

  private var fallbackText: String? {
    guard let storedJSON,
      let object = try? JSONSerialization.jsonObject(with: Data(storedJSON.utf8)) as? [String: Any]
    else { return legacyText.isEmpty ? nil : legacyText }
    return object["plainText"] as? String ?? (legacyText.isEmpty ? nil : legacyText)
  }

  private func receiveStoredContent() {
    traceFocus("receive.request")
    guard pending == nil, saveTask == nil, !runtimeIsPending else { return }
    // A storage echo of our own current value must keep the original SDK's
    // transient emission identity instead of decoding it as an external edit.
    if let document, let storedJSON, (try? document.encodedJSON()) == storedJSON {
      traceFocus("receive.byteEcho")
      return
    }
    do {
      let next = try LorvexRichDocumentAdapter.document(
        taskID: task.id, reminderID: reminder?.id, storedJSON: storedJSON, legacyText: legacyText)
      traceFocus(document == next ? "receive.semanticEcho" : "receive.decodedReplacement", candidate: next)
      document = try saveCoordinator.receiveStoredDocument(next, current: document)
      error = nil
    } catch {
      document = nil
      self.error = error.localizedDescription
    }
  }

  private func beginEditing() {
    do {
      editorDocument = try document ?? LorvexRichDocumentAdapter.document(
        taskID: task.id, reminderID: reminder?.id, storedJSON: storedJSON, legacyText: legacyText)
      editorController = HanlinRichDocumentController()
      editorError = nil; isEditing = true
    } catch { self.error = error.localizedDescription }
  }

  @ViewBuilder private var editor: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if let current = editorDocument {
            HanlinRichDocumentEditor(
              document: Binding(get: { editorDocument ?? current }, set: { editorDocument = $0 }),
              controller: editorController, actions: actionDescriptors,
              perform: { action in
                try LorvexRichDocumentAdapter.acknowledgeDraftAction(
                  action, document: editorDocument ?? current)
              })
          }
          if let editorError {
            Text(editorError).foregroundStyle(.red)
              .accessibilityIdentifier("lorvex-rich-editor-save-error")
          }
        }
        .padding()
      }
      .navigationTitle(copy(reminder == nil ? "Task content" : "Reminder content"))
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(copy("Cancel")) { isEditing = false }
            .disabled(isSavingEditor)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(copy("Save")) {
            Task {
              guard editorDocument != nil else { return }
              isSavingEditor = true
              defer { isSavingEditor = false }
              do {
                try await editorController.commitPendingChanges()
                // Read the binding after the SDK acknowledgement, not before it.
                guard let settled = editorDocument else { throw LorvexRichContentError.saveFailed }
                try await save(try settled.encodedJSON())
                try saveCoordinator.documentController.replaceDocument(settled)
                // The edited document supersedes any retained failed inline
                // draft only after this exact replacement has been persisted.
                pending = nil; document = settled; error = nil
                saveCoordinator.setWriterPending(writerKey, false)
                isEditing = false
              } catch { editorError = error.localizedDescription }
            }
          }
          .disabled(isSavingEditor)
          .accessibilityIdentifier("lorvex-rich-editor-save")
        }
      }
      .interactiveDismissDisabled(isSavingEditor || editorController.hasPendingChanges)
    }
    .frame(minWidth: 320, minHeight: 420)
  }

  private func enqueue(_ next: HanlinRichDocument) {
    guard editable else { return }
    traceFocus("enqueue", candidate: next)
    document = next; pending = next
    saveCoordinator.setWriterPending(writerKey, true)
    startSaving()
  }

  private func startSaving() {
    guard saveTask == nil, pending != nil else { return }
    saveTask = Task {
      // One writer, newest pending snapshot wins. A failure keeps the full
      // document and form state in the view for Retry; it never reports saved.
      while let next = pending {
        pending = nil
        do {
          traceFocus("write.begin", candidate: next)
          try await save(try next.encodedJSON())
          traceFocus("write.committed", candidate: next)
          error = nil
        } catch {
          if pending == nil { pending = next }
          self.error = error.localizedDescription
          break
        }
      }
      saveTask = nil
      saveCoordinator.setWriterPending(writerKey, pending != nil)
      traceFocus("write.settled")
    }
  }

  private func traceFocus(_ event: String, candidate: HanlinRichDocument? = nil) {
    LorvexRichContentFocusTrace.record(
      event, recordID: identityKey, writerID: writerID,
      document: document, storedJSON: storedJSON, candidate: candidate,
      pending: pending != nil, saving: saveTask != nil, editing: isEditing,
      runtimePending: runtimeIsPending, committing: saveCoordinator.isCommitting)
  }

  private func drainHostWrites() async throws {
    startSaving()
    while let task = saveTask { await task.value }
    guard pending == nil else { throw LorvexRichContentError.saveFailed }
  }

  private func performAction(_ action: PresentationAction) async throws -> PresentationValue {
    guard editable,
      action.identity == (try LorvexRichDocumentAdapter.identity(
        taskID: task.id, reminderID: reminder?.id)) else {
      throw LorvexRichContentError.invalidAction
    }
    guard let document, document.parts.contains(where: { $0.id == action.partID }) else {
      throw LorvexRichContentError.invalidAction
    }
    if let url = action.richDocumentURL {
      guard ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
        throw LorvexRichContentError.invalidAction
      }
      openURL(url)
      return .bool(true)
    }
    if let saveTask { await saveTask.value }
    guard pending == nil else { throw LorvexRichContentError.saveFailed }
    if LorvexRichDocumentAdapter.isLocalContentAction(action) {
      return .bool(true)
    }
    let id = try LorvexRichDocumentAdapter.actionID(
      action, taskID: task.id, reminderID: reminder?.id)
    try await perform(id)
    return .object(["ok": .bool(true)])
  }
}
