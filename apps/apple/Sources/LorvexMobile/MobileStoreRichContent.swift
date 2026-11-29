import LorvexCore
import LorvexRichContent

extension MobileStore {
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
