import Charts
import LorvexCore
import SwiftUI
import TaskVisualizationKit

/// A live task overview usable in chat before or after any assistant tool call.
/// All actions enter the original Store and original task/editor routes.
@MainActor
public struct MobileStoreTaskOverviewView: View {
  private let store: MobileStore
  @Environment(\.lorvexTaskWorkspaceAccountID) private var accountID
  @State private var loadState = MobileTaskOverviewLoadState()
  @State private var breakdown = MobileTaskOverviewBreakdown.status
  @State private var selection: MobileTaskOverviewFilter?
  @State private var sheet: OverviewSheet?
  @State private var pending: Set<ActionKey> = []
  @State private var actionFailure: ActionFailure?

  public init(store: MobileStore) {
    self.store = store
  }

  public var body: some View {
    let scope = MobileTaskWorkspaceReadScope(store: store, accountID: accountID)
    let projection = loadState.projection(for: scope)
    let failure =
      loadState.error(for: scope)
      ?? (actionFailure?.scope == scope ? actionFailure?.message : nil)
    return VStack(alignment: .leading, spacing: LorvexDesign.Spacing.m) {
      HStack {
        Text(MobileTaskOverviewCopy.title).font(.headline)
        Spacer()
        Button(MobileTaskOverviewCopy.refresh, systemImage: "arrow.clockwise") {
          Task { await reload(for: scope) }
        }
        .labelStyle(.iconOnly)
        .frame(minWidth: 44, minHeight: 44)
        .disabled(loadState.isLoading(for: scope))
        .accessibilityIdentifier("hanlin.dashboard.refresh")
        Button(MobileTaskWorkspaceCopy.add, systemImage: "plus") {
          present(.create, scope: scope)
        }
        .labelStyle(.iconOnly)
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityIdentifier("hanlin.dashboard.create")
      }
      if let failure {
        Label(failure, systemImage: "exclamationmark.triangle")
          .font(.caption)
          .foregroundStyle(LorvexDesign.Palette.error)
          .accessibilityIdentifier("hanlin.dashboard.error")
      }
      if let projection {
        Text(
          MobileTaskOverviewCopy.sample(
            shown: projection.sampleSize, total: projection.totalMatching)
        )
        .font(.caption).foregroundStyle(Color.secondary)
        .accessibilityIdentifier("hanlin.dashboard.sample")
        if projection.partial {
          Text(MobileTaskOverviewCopy.partial)
            .font(.caption).foregroundStyle(Color.secondary)
            .accessibilityIdentifier("hanlin.dashboard.partial")
        }
        Picker(MobileTaskOverviewCopy.title, selection: $breakdown) {
          Text(MobileTaskOverviewCopy.status).tag(MobileTaskOverviewBreakdown.status)
          Text(MobileTaskOverviewCopy.priority).tag(MobileTaskOverviewBreakdown.priority)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("hanlin.dashboard.breakdown")
        .onChange(of: breakdown) { _, _ in selection = nil }
        chart(projection)
        bucketSelectors(projection)
        taskRows(projection.tasks(matching: selection), scope: scope)
      } else if loadState.isLoading(for: scope) {
        ProgressView().frame(maxWidth: .infinity, minHeight: 100)
      } else if failure != nil {
        Button(MobileTaskWorkspaceCopy.retry) { Task { await reload(for: scope) } }
          .buttonStyle(.bordered)
          .accessibilityIdentifier("hanlin.dashboard.retry")
      }
    }
    .padding(LorvexDesign.Spacing.cardPadding)
    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: LorvexDesign.Radius.m))
    .task(id: MobileTaskWorkspaceReadKey(scope: scope, revision: store.taskWorkspaceRevision)) {
      if !loadState.isActive(scope) {
        dismissCurrentSheet()
        selection = nil
        actionFailure = nil
      }
      loadState.select(scope)
      await reload(for: scope)
    }
    .onDisappear { loadState.cancel() }
    .sheet(item: sheetBinding(for: scope), onDismiss: { Task { await reload(for: scope) } }) { item in
      editor(for: item)
        .id(item.id)
        .onDisappear { item.admission.invalidate() }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("hanlin.dashboard")
  }

  private func chart(_ projection: MobileTaskOverviewProjection) -> some View {
    let buckets = projection.buckets(for: breakdown)
    return Chart(buckets) { bucket in
      BarMark(
        x: .value(breakdown == .status ? MobileTaskOverviewCopy.status : MobileTaskOverviewCopy.priority, bucket.id),
        y: .value(MobileTaskOverviewCopy.tasks, bucket.count)
      )
      .foregroundStyle(bucket.filter.tint)
      .opacity(selection == nil || selection == bucket.filter ? 1 : 0.35)
      .accessibilityLabel(bucket.filter.title)
      .accessibilityValue(Text(bucket.count, format: .number))
    }
    .chartXAxis {
      AxisMarks { value in
        AxisValueLabel {
          if let id = value.as(String.self),
            let bucket = buckets.first(where: { $0.id == id })
          {
            Text(bucket.filter.title)
          }
        }
      }
    }
    .chartXSelection(
      value: Binding(
        get: { selection?.id },
        set: { id in selection = buckets.first { $0.id == id }?.filter })
    )
    .frame(height: 160)
    .accessibilityIdentifier("hanlin.dashboard.chart")
  }

  private func bucketSelectors(_ projection: MobileTaskOverviewProjection) -> some View {
    ScrollView(.horizontal) {
      HStack(spacing: LorvexDesign.Spacing.s) {
        Button(MobileTaskOverviewCopy.all) { selection = nil }
          .buttonStyle(.bordered)
          .accessibilityAddTraits(selection == nil ? .isSelected : [])
          .accessibilityIdentifier("hanlin.dashboard.bucket.all")
        ForEach(projection.buckets(for: breakdown)) { bucket in
          Button {
            selection = bucket.filter
          } label: {
            HStack(spacing: LorvexDesign.Spacing.sm) {
              Text(bucket.filter.title)
              Text(bucket.count, format: .number).monospacedDigit()
            }
          }
          .buttonStyle(.bordered)
          .accessibilityAddTraits(selection == bucket.filter ? .isSelected : [])
          .accessibilityIdentifier("hanlin.dashboard.bucket." + bucket.id)
        }
      }
      .frame(minHeight: 44)
    }
    .scrollIndicators(.hidden)
  }

  @ViewBuilder
  private func taskRows(_ tasks: [LorvexTask], scope: MobileTaskWorkspaceReadScope) -> some View {
    if tasks.isEmpty {
      Text(MobileTaskOverviewCopy.noMatchingTasks)
        .font(.callout).foregroundStyle(Color.secondary)
        .frame(maxWidth: .infinity, minHeight: 60)
        .accessibilityIdentifier("hanlin.dashboard.empty")
    } else {
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(tasks) { task in
            HStack(spacing: LorvexDesign.Spacing.m) {
              Button {
                changeStatus(task, scope: scope)
              } label: {
                LorvexTaskStatusCircle(task: task)
                  .font(.title3)
                  .frame(width: 44, height: 44)
              }
              .buttonStyle(.plain)
              .disabled(pending.contains(ActionKey(scope: scope, taskID: task.id)))
              .accessibilityLabel(
                task.status.isActionable
                  ? MobileTaskOverviewCopy.complete : MobileTaskOverviewCopy.reopen
              )
              .accessibilityValue(task.title)
              .accessibilityIdentifier("hanlin.dashboard.toggle." + task.id)
              Button {
                present(.task(task.id), scope: scope)
              } label: {
                VStack(alignment: .leading, spacing: LorvexDesign.Spacing.xs) {
                  Text(userContent: task.title)
                    .font(.body).frame(maxWidth: .infinity, alignment: .leading)
                  Text(verbatim: task.status.localizedName + " · " + task.priority.localizedPhrase)
                    .font(.caption).foregroundStyle(Color.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .foregroundStyle(.primary)
              .accessibilityIdentifier("hanlin.dashboard.open." + task.id)
            }
            Divider()
          }
        }
      }
      .frame(height: min(CGFloat(tasks.count) * 68, 280))
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("hanlin.dashboard.tasks")
    }
  }

  private func changeStatus(_ task: LorvexTask, scope: MobileTaskWorkspaceReadScope) {
    let key = ActionKey(scope: scope, taskID: task.id)
    guard scope.isCurrent(in: store), loadState.isActive(scope),
      pending.insert(key).inserted
    else { return }
    Task { @MainActor in
      defer { pending.remove(key) }
      guard scope.isCurrent(in: store), loadState.isActive(scope) else { return }
      actionFailure = nil
      do {
        try await store.performVisualTaskAction(
          .moveTask(taskID: task.id, laneID: task.status.isActionable ? "completed" : "open")
        ) { [store, loadState] in
          scope.isCurrent(in: store) && loadState.isActive(scope)
        }
      } catch is CancellationError {
        return
      } catch {
        guard scope.isCurrent(in: store), loadState.isActive(scope), !Task.isCancelled else { return }
        // The existing visual adapter already returns safe, localized copy.
        actionFailure = ActionFailure(scope: scope, message: error.localizedDescription)
      }
      await reload(for: scope)
    }
  }

  private func reload(for scope: MobileTaskWorkspaceReadScope) async {
    guard scope.isCurrent(in: store), loadState.isActive(scope) else { return }
    await loadState.reload(
      scope: scope,
      isCurrent: { scope.isCurrent(in: store) && loadState.isActive(scope) },
      read: { try await MobileTaskOverviewProjection.read(from: store.core) },
      describeError: { error in
        await store.userFacingBannerMessage(for: error, source: "ios.hanlin.dashboard.read")
      })
  }

  private func present(_ content: OverviewSheet.Content, scope: MobileTaskWorkspaceReadScope) {
    guard scope.isCurrent(in: store), loadState.isActive(scope) else { return }
    let admission = MobileTaskWorkspaceEditorAdmission(
      scope: scope, replacing: sheet?.admission,
      isActiveScope: { [loadState] in loadState.isActive(scope) })
    sheet = OverviewSheet(content: content, admission: admission)
  }

  private func sheetBinding(for scope: MobileTaskWorkspaceReadScope) -> Binding<OverviewSheet?> {
    let presentedID = sheet?.id
    return Binding(
      get: {
        guard let sheet, sheet.id == presentedID, sheet.admission.scope == scope,
          sheet.admission.isCurrent(in: store)
        else { return nil }
        return sheet
      },
      set: { value in
        guard let presentedID, sheet?.id == presentedID else { return }
        if value == nil { dismissCurrentSheet() }
      })
  }

  @ViewBuilder
  private func editor(for item: OverviewSheet) -> some View {
    switch item.content {
    case .create:
      MobileVisualTaskCreateSheet(store: store, listID: nil, admission: item.admission)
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
              .accessibilityIdentifier("hanlin.dashboard.detail.close")
            }
          }
      }
      .interactiveDismissDisabled(store.richContentSaveCoordinator.hasPendingChanges)
    }
  }

  private func dismissCurrentSheet() {
    sheet?.admission.invalidate()
    sheet = nil
  }

  private struct ActionFailure {
    let scope: MobileTaskWorkspaceReadScope
    let message: String
  }

  private struct ActionKey: Hashable {
    let scope: MobileTaskWorkspaceReadScope
    let taskID: String
  }

  private struct OverviewSheet: Identifiable {
    enum Content { case task(String), create }
    let content: Content
    let admission: MobileTaskWorkspaceEditorAdmission
    var id: UUID { admission.id }
  }
}

private extension MobileTaskOverviewFilter {
  var tint: Color {
    switch self {
    case .status(let status): status.statusTint
    case .priority(let priority): priority.priorityTint
    }
  }
}

enum MobileTaskOverviewCopy {
  static var title: String {
    String(
      localized: "hanlin.dashboard.title", defaultValue: "Task overview",
      table: "Localizable", bundle: MobileL10n.bundle)
  }
  static func sample(shown: Int, total: Int) -> String {
    String(
      localized: "hanlin.dashboard.sample",
      defaultValue: "Tasks shown: \(shown) of \(total)",
      table: "Localizable", bundle: MobileL10n.bundle)
  }
  static var partial: String {
    String(
      localized: "hanlin.dashboard.partial", defaultValue: "Charts and groups use the tasks shown.",
      table: "Localizable", bundle: MobileL10n.bundle)
  }
  static var refresh: String {
    String(
      localized: "mobileCommand.refresh", defaultValue: "Refresh",
      table: "Localizable", bundle: MobileL10n.bundle)
  }
  static var status: String {
    String(
      localized: "settings.sync.status", defaultValue: "Status",
      table: "Localizable", bundle: MobileL10n.bundle)
  }
  static var priority: String {
    String(
      localized: "task_detail.picker.priority", defaultValue: "Priority",
      table: "Localizable", bundle: MobileL10n.bundle)
  }
  static var tasks: String {
    String(
      localized: "destination.tasks", defaultValue: "Tasks",
      table: "Localizable", bundle: MobileL10n.bundle)
  }
  static var all: String {
    String(
      localized: "tasks.scope.all", defaultValue: "All",
      table: "Localizable", bundle: MobileL10n.bundle)
  }
  static var noMatchingTasks: String {
    String(
      localized: "dependency.no_matching_tasks", defaultValue: "No Matching Tasks",
      table: "Localizable", bundle: MobileL10n.bundle)
  }
  static var complete: String {
    String(
      localized: "action.complete", defaultValue: "Complete",
      table: "Localizable", bundle: MobileL10n.bundle)
  }
  static var reopen: String {
    String(
      localized: "action.reopen", defaultValue: "Reopen",
      table: "Localizable", bundle: MobileL10n.bundle)
  }
}
