import Foundation
import GRDB
import LorvexDomain
import LorvexRuntime
import LorvexStore
import LorvexSync
import LorvexWorkflow

extension SwiftLorvexCoreService: LorvexRichContentServicing {
  public func setTaskReminderRichContent(
    taskID: LorvexTask.ID, reminderID: TaskReminder.ID, richContent: String?
  ) async throws -> LorvexTask {
    let canonical = try richContent.map(RichContentDocument.canonicalJSON)
    return try withWrite { db, hlc, deviceId in
      let before = try TaskResponse.loadEnrichedTaskJSON(db, taskId: TaskId(trusted: taskID))
      guard
        let reminder = try Row.fetchOne(
          db, sql: "SELECT rich_content, version FROM task_reminders WHERE id = ? AND task_id = ?",
          arguments: [reminderID, taskID])
      else {
        throw StoreError.notFound(entity: EntityName.taskReminder, id: reminderID)
      }
      let old: String? = reminder["rich_content"]
      guard canonical != old else { return try SwiftLorvexTaskDeserializers.task(before) }
      let floor: String = reminder["version"]
      let version = try VersionFloor.mint(
        hlc: hlc, existingVersion: floor,
        entityType: EntityName.taskReminder, entityId: reminderID)
      try db.execute(
        sql: "UPDATE task_reminders SET rich_content = ?, version = ? WHERE id = ? AND task_id = ? AND version = ?",
        arguments: [canonical, version, reminderID, taskID, floor])
      guard db.changesCount == 1 else {
        throw StoreError.staleVersion(entity: EntityName.taskReminder, id: reminderID)
      }
      try self.enqueueUpsert(
        db, hlc: hlc, deviceId: deviceId, kind: .taskReminder, entityId: reminderID)
      let after = try TaskResponse.loadEnrichedTaskJSON(db, taskId: TaskId(trusted: taskID))
      try self.writeChangelogRow(
        db,
        ChangelogEntry(
          operation: "set_reminder_rich_content", entityId: taskID,
          summary: "Updated reminder content for '\(TaskResponse.taskTitle(after))'",
          before: before, after: after), deviceId: deviceId)
      return try SwiftLorvexTaskDeserializers.task(after)
    }
  }

  /// Keeps the reminder's identity and document while moving its actual
  /// notification. A user-requested reschedule is new delivery intent.
  public func rescheduleTaskReminder(
    taskID: LorvexTask.ID, reminderID: TaskReminder.ID, reminderAt: String
  ) async throws -> LorvexTask {
    guard let instant = SyncTimestampFormat.canonicalizeRfc3339Instant(reminderAt) else {
      throw StoreError.validation("Reminder time must be a valid RFC 3339 date and time.")
    }
    return try withWrite { db, hlc, deviceId in
      let before = try TaskResponse.loadEnrichedTaskJSON(db, taskId: TaskId(trusted: taskID))
      guard let task = try TaskRepo.Read.getTask(db, taskId: TaskId(trusted: taskID)),
        TaskStatus.parse(task.core.status)?.isActive == true
      else {
        throw StoreError.validation("Reopen the task before rescheduling its reminder.")
      }
      guard
        let reminder = try Row.fetchOne(
          db, sql: "SELECT version FROM task_reminders WHERE id = ? AND task_id = ? AND cancelled_at IS NULL",
          arguments: [reminderID, taskID])
      else {
        throw StoreError.notFound(entity: EntityName.taskReminder, id: reminderID)
      }
      let floor: String = reminder["version"]
      let version = try VersionFloor.mint(
        hlc: hlc, existingVersion: floor,
        entityType: EntityName.taskReminder, entityId: reminderID)
      let (localTime, zone) = try ReminderAnchor.resolveTaskReminderLocalAnchor(
        db, reminderAtRfc3339: instant)
      try db.execute(
        sql:
          "UPDATE task_reminders SET reminder_at = ?, original_local_time = ?, original_tz = ?, dismissed_at = NULL, version = ? WHERE id = ? AND task_id = ? AND version = ?",
        arguments: [instant, localTime, zone, version, reminderID, taskID, floor])
      guard db.changesCount == 1 else {
        throw StoreError.staleVersion(entity: EntityName.taskReminder, id: reminderID)
      }
      try db.execute(
        sql: "DELETE FROM task_reminder_delivery_state WHERE reminder_id = ?", arguments: [reminderID])
      try self.enqueueUpsert(
        db, hlc: hlc, deviceId: deviceId, kind: .taskReminder, entityId: reminderID)
      let after = try TaskResponse.loadEnrichedTaskJSON(db, taskId: TaskId(trusted: taskID))
      try self.writeChangelogRow(
        db,
        ChangelogEntry(
          operation: "reschedule_reminder", entityId: taskID,
          summary: "Rescheduled reminder for '\(TaskResponse.taskTitle(after))'",
          before: before, after: after), deviceId: deviceId)
      return try SwiftLorvexTaskDeserializers.task(after)
    }
  }
}
