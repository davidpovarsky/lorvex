import LorvexCore
import LorvexRichContent

extension AppStore {
  @discardableResult
  func navigateAfterSavingRichContent(_ action: @escaping @MainActor () -> Void) -> Task<Void, Never>? {
    richContentSaveCoordinator.performAfterSaving(action) { [weak self] error in
      self?.errorMessage = error.localizedDescription
    }
  }

  func saveRichContent(
    taskID: String, reminderID: String?, encodedJSON: String?
  ) async throws {
    let updated = try await LorvexRichDocumentAdapter.save(
      core: core, taskID: taskID, reminderID: reminderID, encodedJSON: encodedJSON)
    replaceTask(updated)
    await rescheduleTodayTaskReminders()
  }

  func performRichContentAction(
    _ action: String, taskID: String, reminderID: String?
  ) async throws {
    let updated = try await LorvexRichDocumentAdapter.performCanonical(
      action, core: core, taskID: taskID, reminderID: reminderID)
    replaceTask(updated)
    await rescheduleTodayTaskReminders()
  }
}
