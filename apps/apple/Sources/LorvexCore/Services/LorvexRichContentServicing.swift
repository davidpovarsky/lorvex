import Foundation

/// Optional capability kept separate from the established core protocol so
/// read-only/demo adapters never claim to persist authored reminder documents.
public protocol LorvexRichContentServicing: Sendable {
  func setTaskReminderRichContent(
    taskID: LorvexTask.ID, reminderID: TaskReminder.ID, richContent: String?
  ) async throws -> LorvexTask

  func rescheduleTaskReminder(
    taskID: LorvexTask.ID, reminderID: TaskReminder.ID, reminderAt: String
  ) async throws -> LorvexTask
}

extension LorvexTaskServicing {
  public func setTaskRichContent(
    taskID: LorvexTask.ID, richContent: String?
  ) async throws -> LorvexTask {
    try await updateTask(
      TaskUpdateDraft(id: taskID, richContent: richContent.map { .set($0) } ?? .clear))
  }
}
