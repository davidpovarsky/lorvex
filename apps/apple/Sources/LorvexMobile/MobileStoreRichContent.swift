import LorvexCore
import LorvexRichContent

extension MobileStore {
  /// A close or navigation request owns its entire mutation, after both the
  /// original SDK and the existing task/reminder writers acknowledge the edit.
  @discardableResult
  func navigateAfterSavingRichContent(_ action: @escaping @MainActor () -> Void) -> Task<Void, Never>? {
    richContentSaveCoordinator.performAfterSaving(action) { [weak self] error in
      self?.errorMessage = error.localizedDescription
    }
  }

  func commitRichContentBeforeLeaving() async -> Bool {
    do {
      try await richContentSaveCoordinator.commitPendingChanges()
      return true
    } catch {
      errorMessage = error.localizedDescription
      return false
    }
  }

  public func saveRichContent(
    taskID: String, reminderID: String?, encodedJSON: String?
  ) async -> Bool {
    await mutateTaskReturningTask(id: taskID) {
      try await LorvexRichDocumentAdapter.save(
        core: core, taskID: taskID, reminderID: reminderID, encodedJSON: encodedJSON)
    }
  }

  public func performRichContentAction(
    _ action: String, taskID: String, reminderID: String?
  ) async -> Bool {
    await mutateTaskReturningTask(id: taskID) {
      try await LorvexRichDocumentAdapter.performCanonical(
        action, core: core, taskID: taskID, reminderID: reminderID)
    }
  }
}
