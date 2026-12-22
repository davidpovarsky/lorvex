import Foundation
import LorvexCore
import LorvexSystemIntents

extension AppStore {
  /// Goes where a stored request asks. The navigation is done on return unless
  /// a rich document still has to save, in which case the task returned saves,
  /// navigates, and loads. Otherwise the task, if any, loads what the
  /// destination shows. A refresh waits for it, because it closes the detail
  /// of a task no list holds.
  @discardableResult
  func applyPendingIntentHandoff() -> Task<Void, Never>? {
    var load: (() async -> Void)?
    // The request is consumed only once the save succeeds, so a failed save
    // leaves it for the next activation.
    let navigation = navigateAfterSavingRichContent { [self] in
      let route: LorvexDeepLinkRoute
      if let taskID = LorvexIntentHandoff.consumeTaskID() {
        route = .task(taskID)
      } else if let destination = LorvexIntentHandoff.consumeDestination() {
        route = .destination(destination)
      } else {
        return
      }
      load = applyRouteNavigation(route)
    }
    guard navigation != nil || load != nil else { return nil }
    return Task {
      await navigation?.value
      await load?()
    }
  }

  func openDeepLink(_ url: URL) async {
    guard let route = LorvexDeepLinkRoute(url: url) else { return }
    await openDeepLinkRoute(route)
  }

  func openDeepLinkRoute(_ route: LorvexDeepLinkRoute) async {
    var load: (() async -> Void)?
    let navigation = navigateAfterSavingRichContent { [self] in
      load = applyRouteNavigation(route)
    }
    await navigation?.value
    await load?()
  }

  /// Sets the synchronous navigation state for `route` (so continuation surfaces
  /// navigate instantly) and returns an async detail-load closure when the route
  /// needs one loaded (an off-screen task, a list detail, or a review-day
  /// switch), or nil otherwise. The single entry point shared by deep links,
  /// Handoff/Siri, and Spotlight.
  @discardableResult
  func applyRouteNavigation(_ route: LorvexDeepLinkRoute) -> (() async -> Void)? {
    switch route {
    case .destination(let destination):
      if destination == .tasks { setTaskWorkspaceListScope(nil) }
      selection = destination
      return nil
    case .calendarDay(let day):
      searchText = ""
      calendarPendingDayKey = day
      selection = .calendar
      return nil
    case .task(let id):
      setTaskWorkspaceListScope(nil)
      selectedTaskID = id
      selection = .tasks
      if todayTask(id: id) != nil {
        syncSelectedTaskDraft()
        return nil
      }
      return { [weak self] in await self?.loadSelectedTaskDetail() }
    case .list(let id):
      selectedListID = id
      selection = .lists
      return { [weak self] in await self?.loadSelectedListDetailForUI() }
    case .habit(let id):
      selectedHabitID = id
      selection = .habits
      return nil
    case .review(let date):
      selection = .reviews
      let query = searchText
      let mode = mainReviewMode
      return { [weak self] in
        guard let self else { return }
        await selectReviewDay(date) {
          guard selection == .reviews, searchText == query, mainReviewMode == mode else { return }
          searchText = ""
          mainReviewMode = .daily
        }
      }
    }
  }
}
