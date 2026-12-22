import Foundation
import LorvexCore

enum MobileTaskOverviewBreakdown: String, CaseIterable, Identifiable {
  case status, priority
  var id: String { rawValue }
}

/// Bucket identity is a domain value. Display copy never becomes a query.
enum MobileTaskOverviewFilter: Hashable, Sendable {
  case status(LorvexTask.Status)
  case priority(LorvexTask.Priority)

  var id: String {
    switch self {
    case .status(let status): "status." + status.rawValue
    case .priority(let priority): "priority." + priority.rawValue
    }
  }

  var title: String {
    switch self {
    case .status(let status): status.localizedName
    case .priority(let priority): priority.localizedName
    }
  }

  func includes(_ task: LorvexTask) -> Bool {
    switch self {
    case .status(let status): task.status == status
    case .priority(let priority): task.priority == priority
    }
  }
}

struct MobileTaskOverviewBucket: Identifiable, Equatable, Sendable {
  let filter: MobileTaskOverviewFilter
  let count: Int
  var id: String { filter.id }
}

/// A transient projection of the same bounded all-status query as get_summary.
/// Counts describe this sample, and rows retain the Core's order and task IDs.
struct MobileTaskOverviewProjection: Equatable, Sendable {
  let tasks: [LorvexTask]
  let totalMatching: Int
  let partial: Bool
  var sampleSize: Int { tasks.count }
  var actionableCount: Int { tasks.filter { $0.status.isActionable }.count }
  var completedCount: Int { tasks.filter { $0.status == .completed }.count }

  init(page: TaskPageResult) {
    tasks = page.tasks
    totalMatching = page.totalMatching
    partial = page.truncated
  }

  @MainActor
  static func read(from core: any LorvexCoreServicing) async throws -> Self {
    let page = try await core.listTasks(
      status: "all", listID: nil, priority: nil, text: nil, limit: 200, offset: 0)
    return Self(page: page)
  }

  func buckets(for breakdown: MobileTaskOverviewBreakdown) -> [MobileTaskOverviewBucket] {
    let filters: [MobileTaskOverviewFilter]
    switch breakdown {
    case .status:
      filters = [
        .status(.open), .status(.inProgress), .status(.someday),
        .status(.completed), .status(.cancelled),
      ]
    case .priority:
      filters = LorvexTask.Priority.allCases.map(MobileTaskOverviewFilter.priority)
    }
    return filters.map { filter in
      MobileTaskOverviewBucket(filter: filter, count: tasks.filter(filter.includes).count)
    }
  }

  func tasks(matching filter: MobileTaskOverviewFilter?) -> [LorvexTask] {
    guard let filter else { return tasks }
    return tasks.filter(filter.includes)
  }
}
