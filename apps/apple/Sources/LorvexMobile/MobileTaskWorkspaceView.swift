import LorvexCore
import SwiftUI
import TaskVisualizationKit

/// The same live task workspace is mounted in navigation and in Hanlin chat.
/// The view owns only its projection and presentation, never persisted tasks.
@MainActor
public struct MobileTaskWorkspaceView: View {
  private let store: MobileStore
  private let initialPresentation: TaskWorkspacePresentation
  private let rootTaskID: String?
  private let listID: String?
  private let embedded: Bool
  @Environment(\.lorvexTaskWorkspaceAccountID) private var accountID
  @Environment(\.lorvexTaskWorkspaceGraphOverlayExclusionFrame) private var graphOverlayExclusionFrame
  @Environment(\.lorvexTaskWorkspaceGraphBottomControlsReporter) private var reportGraphBottomControls
  @State private var graphBottomControlsAdmission: GraphBottomControlsAdmission?
  @State private var loadState = MobileTaskWorkspaceLoadState()
  @State private var sheet: WorkspaceSheet?
  @State private var undoFailure: String?
  @State private var showsMatrix = false

  /// String boundary keeps the app executable from linking a second static
  /// copy of the visualization package already owned by LorvexMobile.
  public init(
    store: MobileStore, presentationName: String = "graph",
    rootTaskID: String? = nil, listID: String? = nil, embedded: Bool = false
  ) {
    self.init(
      store: store, initialPresentation: TaskWorkspacePresentation(rawValue: presentationName) ?? .graph,
      rootTaskID: rootTaskID, listID: listID, embedded: embedded)
    _showsMatrix = State(initialValue: presentationName == "matrix")
  }

  public init(
    store: MobileStore, initialPresentation: TaskWorkspacePresentation,
    rootTaskID: String? = nil, listID: String? = nil, embedded: Bool = false
  ) {
    self.store = store
    self.initialPresentation = initialPresentation
    self.rootTaskID = rootTaskID
    self.listID = listID
    self.embedded = embedded
  }

  public var body: some View {
    Group {
      if embedded { workspace }
      else {
        workspace
          .navigationTitle(MobileTaskWorkspaceCopy.title)
          #if os(iOS)
          .navigationBarTitleDisplayMode(.inline)
          #endif
          .toolbar {
            Button(MobileTaskWorkspaceCopy.refresh, systemImage: "arrow.clockwise") {
              Task { await reload(for: readScope) }
            }
            .accessibilityIdentifier("lorvex.visual.refresh")
          }
      }
    }
  }

  private var readScope: MobileTaskWorkspaceReadScope {
    .init(store: store, accountID: accountID, rootTaskID: rootTaskID, listID: listID)
  }

  private var workspace: some View {
    let scope = readScope
    let snapshot = loadState.snapshot(for: scope)
    let loadError = loadState.error(for: scope)
    // The live graph footer can report an intrinsic width beyond its proposal.
    // Give both presentations the actual host viewport, including in RTL.
    return GeometryReader { viewport in
      VStack(spacing: 0) {
        if let loadError {
          HStack {
            Label(loadError, systemImage: "exclamationmark.triangle")
              .font(.caption)
            Spacer()
            Button(MobileTaskWorkspaceCopy.retry) { Task { await reload(for: scope) } }
              .accessibilityIdentifier("lorvex.visual.retry")
          }
          .padding(LorvexDesign.Spacing.m)
          .background(LorvexDesign.Palette.warning.opacity(0.12))
        }
        if let snapshot {
          if let offer = store.undoOffer, scope.isCurrent(in: store) {
            HStack {
              Text(verbatim: offer.message).font(.caption).frame(maxWidth: .infinity, alignment: .leading)
              Button(MobileUndoCopy.undo, systemImage: "arrow.uturn.backward") {
                Task { await undo(offerID: offer.id, scope: scope) }
              }
              .buttonStyle(.bordered)
              .frame(minHeight: 44)
              .accessibilityIdentifier("lorvex.visual.undo")
            }
            .padding(.horizontal, LorvexDesign.Spacing.m)
          }
          Picker(MobileTaskWorkspaceCopy.title, selection: $showsMatrix) {
            Text(MobileTaskWorkspaceCopy.title).tag(false)
            Text(MobileTaskMatrixCopy.title).tag(true)
          }
          .pickerStyle(.segmented)
          .padding(.horizontal, LorvexDesign.Spacing.m)
          .padding(.vertical, LorvexDesign.Spacing.s)
          .accessibilityIdentifier("lorvex.visual.presentation")
          ZStack {
            // Keep the original view identity while Matrix is visible so the
            // selected shared tab, zoom and pan survive returning to it.
            TaskWorkspaceView(
              snapshot: snapshot, initialPresentation: initialPresentation,
              presentationState: presentationStateBinding(for: snapshot),
              graphBottomOverlayExclusionFrame: graphOverlayExclusionFrame,
              onBottomControlsFrameChange: bottomControlsReporter(for: scope),
              onAction: { action in try await perform(action, scope: scope) })
              .opacity(showsMatrix ? 0 : 1)
              .allowsHitTesting(!showsMatrix)
              .accessibilityHidden(showsMatrix)
            if showsMatrix {
              MobileTaskMatrixView(
                snapshot: snapshot,
                entries: MobileTaskMatrixProjection.entries(
                  snapshot: snapshot, canonicalTasks: store.taskCache, logicalDay: store.logicalTodayString),
                onAction: { action in try await perform(action, scope: scope) },
                edit: { task, field in
                  guard scope.isCurrent(in: store), loadState.isActive(scope) else { return }
                  present(.field(task, field), scope: scope)
                })
            }
          }
          .id(scope)
        } else if loadError == nil {
          ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          MobileEmptyState(icon: "point.3.connected.trianglepath.dotted",
                           title: MobileTaskWorkspaceCopy.unavailable)
            .detailPlaceholder()
        }
      }
      .frame(width: viewport.size.width, height: viewport.size.height, alignment: .top)
    }
    .task(id: MobileTaskWorkspaceReadKey(scope: scope, revision: store.taskWorkspaceRevision)) {
      if !loadState.isActive(scope) {
        dismissCurrentSheet()
        undoFailure = nil
      }
      loadState.select(scope)
      await reload(for: scope)
    }
    .onAppear {
      if graphBottomControlsAdmission == nil { graphBottomControlsAdmission = .init(scope: scope) }
    }
    .onChange(of: scope) { _, _ in resetBottomControlsOwner(for: scope) }
    .onChange(of: showsMatrix) { _, matrix in
      // On return, the original Kit republishes its retained frame when the
      // callback becomes non-nil. Keep this owner so that report is not cleared.
      if matrix { resetBottomControlsOwner(for: scope) }
    }
    .onDisappear {
      clearBottomControlsFrame()
      graphBottomControlsAdmission = nil
      loadState.cancel()
    }
    .sheet(item: sheetBinding(for: scope), onDismiss: { Task { await reload(for: scope) } }) { item in
      Group {
        switch item.content {
        case .task(let id):
          NavigationStack {
            MobileStoreRouteView(route: .task(id), store: store, parentHandlesTaskDismissal: true)
              .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                  Button(MobileTaskWorkspaceCopy.close) {
                    store.navigateAfterSavingRichContent {
                      guard item.admission.isCurrent(in: store), sheet?.id == item.id else { return }
                      dismissCurrentSheet()
                    }
                  }
                    .disabled(store.richContentSaveCoordinator.isCommitting)
                    .accessibilityIdentifier("lorvex.visual.detail.close")
                }
              }
          }
          .interactiveDismissDisabled(store.richContentSaveCoordinator.hasPendingChanges)
        case .create:
          MobileVisualTaskCreateSheet(store: store, listID: listID, admission: item.admission)
        case .field(let task, let field):
          MobileMatrixTaskFieldSheet(store: store, task: task, field: field, admission: item.admission)
        }
      }
      .id(item.id)
      .onDisappear { item.admission.invalidate() }
    }
    .alert(MobileTaskWorkspaceCopy.failed, isPresented: Binding(
      get: { undoFailure != nil && scope.isCurrent(in: store) && loadState.isActive(scope) },
      set: { value in
        if !value, scope.isCurrent(in: store), loadState.isActive(scope) { undoFailure = nil }
      }
    )) {
      Button(MobileTaskWorkspaceCopy.close) {
        guard scope.isCurrent(in: store), loadState.isActive(scope) else { return }
        if store.errorMessage == undoFailure { store.errorMessage = nil }
        undoFailure = nil
      }
    } message: {
      Text(undoFailure ?? MobileTaskWorkspaceCopy.failed)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("lorvex.visual.workspace")
  }

  private func bottomControlsReporter(
    for scope: MobileTaskWorkspaceReadScope
  ) -> (@MainActor (CGRect?) -> Void)? {
    guard !embedded, !showsMatrix, let admission = graphBottomControlsAdmission,
      admission.scope == scope, let reportGraphBottomControls else { return nil }
    let owner = admission.owner
    return { frame in
      if frame != nil {
        guard graphBottomControlsAdmission?.owner == owner, !showsMatrix,
          scope.isCurrent(in: store), loadState.isActive(scope) else { return }
      }
      reportGraphBottomControls(owner, frame)
    }
  }

  private func clearBottomControlsFrame() {
    if let owner = graphBottomControlsAdmission?.owner { reportGraphBottomControls?(owner, nil) }
  }

  private func resetBottomControlsOwner(for scope: MobileTaskWorkspaceReadScope) {
    guard graphBottomControlsAdmission != nil else { return }
    clearBottomControlsFrame()
    graphBottomControlsAdmission = .init(scope: scope)
  }

  private struct GraphBottomControlsAdmission {
    let owner = UUID()
    let scope: MobileTaskWorkspaceReadScope
  }

  private func presentationStateBinding(
    for snapshot: TaskWorkspaceSnapshot
  ) -> Binding<TaskWorkspacePresentationState> {
    store.taskWorkspacePreferences.binding(
      accountID: accountID, rootTaskID: rootTaskID, listID: listID,
      visibleLaneIDs: Set(snapshot.lanes.map(\.id)))
  }

  private func sheetBinding(for scope: MobileTaskWorkspaceReadScope) -> Binding<WorkspaceSheet?> {
    let presentedID = sheet?.id
    return Binding(
      get: {
        guard let sheet, sheet.id == presentedID, sheet.admission.scope == scope,
          sheet.admission.isCurrent(in: store) else { return nil }
        return sheet
      },
      set: { value in
        // SwiftUI may finish dismissing an older presentation after the same
        // task/field has opened again. Only that exact presentation can clear it.
        guard let presentedID, sheet?.id == presentedID else { return }
        if value == nil { dismissCurrentSheet() }
      })
  }

  private func present(_ content: WorkspaceSheet.Content, scope: MobileTaskWorkspaceReadScope) {
    guard scope.isCurrent(in: store), loadState.isActive(scope) else { return }
    let admission = MobileTaskWorkspaceEditorAdmission(
      scope: scope, replacing: sheet?.admission, isActiveScope: { [loadState] in loadState.isActive(scope) })
    sheet = WorkspaceSheet(content: content, admission: admission)
  }

  private func dismissCurrentSheet() {
    sheet?.admission.invalidate()
    sheet = nil
  }

  private func reload(for scope: MobileTaskWorkspaceReadScope) async {
    guard scope.isCurrent(in: store), loadState.isActive(scope) else { return }
    await loadState.reload(
      scope: scope,
      isCurrent: { scope.isCurrent(in: store) && loadState.isActive(scope) },
      read: {
        try await store.loadVisualTaskWorkspace(
          rootTaskID: scope.rootTaskID, listID: scope.listID,
          isCurrentScope: { scope.isCurrent(in: store) && loadState.isActive(scope) })
      },
      describeError: { error in
        await store.userFacingBannerMessage(for: error, source: "ios.visual_tasks.read")
      })
  }

  private func undo(offerID: UUID, scope: MobileTaskWorkspaceReadScope) async {
    // The original undo may wait for another mutation; recheck its account and
    // offer after that wait, before handing it the canonical action.
    await store.waitUntilTaskMutationsSettle()
    guard scope.isCurrent(in: store), loadState.isActive(scope),
      store.undoOffer?.id == offerID else { return }
    await store.performUndoOffer()
    guard scope.isCurrent(in: store), loadState.isActive(scope) else { return }
    undoFailure = store.errorMessage
    await reload(for: scope)
  }

  private func perform(_ action: TaskWorkspaceAction, scope: MobileTaskWorkspaceReadScope) async throws {
    guard scope.isCurrent(in: store), loadState.isActive(scope) else { throw CancellationError() }
    switch action {
    case .openTask(let id):
      present(.task(id), scope: scope)
    case .createTask:
      present(.create, scope: scope)
    default:
      do {
        try await store.performVisualTaskAction(action) { [store, loadState] in
          scope.isCurrent(in: store) && loadState.isActive(scope)
        }
      } catch {
        await reload(for: scope)
        throw error
      }
      // A committed write remains successful if navigation or a read changes.
      await reload(for: scope)
    }
  }

  private struct WorkspaceSheet: Identifiable {
    enum Content {
      case task(String), create, field(LorvexTask, MobileTaskField)
    }

    let content: Content
    let admission: MobileTaskWorkspaceEditorAdmission
    var id: UUID { admission.id }
  }
}

/// The original field editor supplies all date/priority controls. Its draft is
/// projected to one field at save time, so stale unrelated values never write.
@MainActor
private struct MobileMatrixTaskFieldSheet: View {
  let store: MobileStore
  let task: LorvexTask
  let field: MobileTaskField
  let admission: MobileTaskWorkspaceEditorAdmission
  @Environment(\.dismiss) private var dismiss
  @State private var isSaving = false
  @State private var error: String?

  var body: some View {
    MobileTaskFieldEditor(
      field: field,
      draft: MobileTaskEditDraft(
        task: task, defaultDay: store.logicalTodayPickerDate),
      lists: [], currentListID: task.listID,
      today: PlannedDayBridge.displayDate(forLogicalDay: store.logicalTodayString) ?? .now,
      tagSuggestions: [], searchDependencyCandidates: { _, _ in [] }, resolveDependencyTasks: { _ in [] },
      isSaving: isSaving,
      save: save, moveToList: { _ in }, cancel: {
        guard !isSaving, admission.isCurrent(in: store) else { return }
        admission.invalidate()
        dismiss()
      })
      .alert(MobileTaskWorkspaceCopy.failed, isPresented: Binding(
        get: { error != nil && admission.isCurrent(in: store) },
        set: { if !$0, admission.isCurrent(in: store) { error = nil } }
      )) {
        Button(MobileTaskWorkspaceCopy.close) {
          if admission.isCurrent(in: store) { error = nil }
        }
      } message: {
        Text(error ?? MobileTaskWorkspaceCopy.failed)
      }
  }

  private func save(_ draft: MobileTaskEditDraft) async {
    guard !isSaving, admission.isCurrent(in: store) else { return }
    isSaving = true
    defer { if admission.isCurrent(in: store) { isSaving = false } }
    do {
      try await admission.perform(in: store) {
        try await store.saveMatrixTaskField(field, draft: draft)
      }
      guard admission.isCurrent(in: store), !Task.isCancelled else { return }
      admission.invalidate()
      dismiss()
    } catch {
      guard admission.isCurrent(in: store), !Task.isCancelled else { return }
      let message = await store.userFacingBannerMessage(for: error, source: "ios.visual_tasks.matrix")
      guard admission.isCurrent(in: store), !Task.isCancelled else { return }
      self.error = message
    }
  }
}

@MainActor
struct MobileVisualTaskCreateSheet: View {
  let store: MobileStore
  let listID: String?
  let admission: MobileTaskWorkspaceEditorAdmission
  @Environment(\.dismiss) private var dismiss
  @State private var title = ""
  @State private var notes = ""
  @State private var isSaving = false
  @State private var error: String?

  var body: some View {
    NavigationStack {
      Form {
        TextField(MobileTaskWorkspaceCopy.titlePrompt, text: $title)
          .accessibilityIdentifier("lorvex.visual.create.title")
        TextField(MobileTaskWorkspaceCopy.notes, text: $notes, axis: .vertical)
          .lineLimit(3...6)
        if let error { Text(error).foregroundStyle(LorvexDesign.Palette.error) }
      }
      .navigationTitle(MobileTaskWorkspaceCopy.add)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(MobileTaskWorkspaceCopy.cancel) {
            guard admission.isCurrent(in: store) else { return }
            admission.invalidate()
            dismiss()
          }
          .disabled(isSaving)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(MobileTaskWorkspaceCopy.add) { Task { await save() } }
            .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("lorvex.visual.create.save")
        }
      }
    }
    .interactiveDismissDisabled(isSaving)
  }

  private func save() async {
    guard !isSaving, admission.isCurrent(in: store) else { return }
    isSaving = true
    defer { if admission.isCurrent(in: store) { isSaving = false } }
    do {
      _ = try await admission.perform(in: store) {
        try await store.createPlannedTask(TaskCreateDraft(
          title: title.trimmingCharacters(in: .whitespacesAndNewlines),
          notes: notes, listID: listID))
      }
      guard admission.isCurrent(in: store), !Task.isCancelled else { return }
      admission.invalidate()
      dismiss()
    } catch {
      guard admission.isCurrent(in: store), !Task.isCancelled else { return }
      let message = await store.userFacingBannerMessage(for: error, source: "ios.visual_tasks.create")
      guard admission.isCurrent(in: store), !Task.isCancelled else { return }
      self.error = message
    }
  }
}
