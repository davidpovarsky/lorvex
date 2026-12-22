import Foundation
import GRDB
import LorvexDomain
import LorvexStore

public enum HabitCompletionError: Error, Equatable, Sendable {
  case invalidDate(String)
  case habitNotFound(String)
  case archivedHabit(String)
  case invalidWeekday(Int)
  case invalidDayOfMonth(Int)
}

/// A dated habit check-in or removal inside the caller's existing transaction.
/// The caller owns audit, local change sequencing and post-commit publication.
public struct HabitCompletionCommand: Sendable {
  public enum Action: Sendable { case complete, uncomplete }

  public struct Outcome: Sendable {
    public let changed: Bool
    public let justReached: Int?
  }

  public let action: Action
  public let habitId: String
  public let date: String

  public init(action: Action, habitId: String, date: String) throws {
    try HabitCompletionQueries.validateCompletionDate(date)
    self.action = action
    self.habitId = habitId
    self.date = date
  }

  public func execute(
    _ db: Database, hlc: HlcSession, deviceId: String,
    timestamp: () -> String = { SyncTimestampFormat.syncTimestampNow() }
  ) throws -> Outcome {
    let habitRow = try HabitCompletionQueries.activeHabitRow(db, id: habitId)
    switch action {
    case .complete:
      return try complete(
        db, habitRow: habitRow, hlc: hlc, deviceId: deviceId,
        timestamp: timestamp)
    case .uncomplete:
      return try uncomplete(db, hlc: hlc, deviceId: deviceId)
    }
  }

  private func complete(
    _ db: Database, habitRow: Row, hlc: HlcSession, deviceId: String,
    timestamp: () -> String
  ) throws -> Outcome {
    let id = habitId
    let context = try HabitCompletionQueries.habitMilestoneContext(db, id: id, row: habitRow)
    let targetCount = Int(context.targetCount)
    let existing = try Row.fetchOne(
      db,
      sql: "SELECT value, version FROM habit_completions "
        + "WHERE habit_id = ? AND completed_date = ?",
      arguments: [id, date])
    let current: Int = existing?["value"] ?? 0
    // The deployed account server runs this same command and brings a value
    // above the target down to it, so the app must agree with it.
    let next = min(current + 1, targetCount)
    guard next != current else { return Outcome(changed: false, justReached: nil) }

    let totalBefore = try HabitCompletionQueries.habitTotalCompletions(db, id: id)
    let prevMetric = try HabitCompletionQueries.habitMilestoneMetricValue(
      db, habitId: id, metric: context.metric, cadence: context.cadence,
      targetCount: context.targetCount, totalCompletions: totalBefore, today: date)

    let existingVersion: String? = existing?["version"]
    let version = try VersionFloor.mint(
      hlc: hlc, existingVersion: existingVersion,
      entityType: EntityKind.habitCompletion.asString, entityId: "\(id):\(date)")
    let now = timestamp()
    try db.execute(
      sql: """
        INSERT INTO habit_completions
          (habit_id, completed_date, value, version, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(habit_id, completed_date) DO UPDATE SET
          value = excluded.value, version = excluded.version, updated_at = excluded.updated_at
        """,
      arguments: [id, date, next, version, now, now])
    try Self.enqueueHabitCompletionUpsert(
      db, hlc: hlc, deviceId: deviceId, habitId: id, completedDate: date)
    try Self.removeHabitSkipInTx(db, hlc: hlc, deviceId: deviceId, habitId: id, date: date)

    let newMetric = try HabitCompletionQueries.habitMilestoneMetricValue(
      db, habitId: id, metric: context.metric, cadence: context.cadence,
      targetCount: context.targetCount, totalCompletions: totalBefore + (next - current),
      today: date)
    let reached = justReachedHabitMilestone(
      prev: prevMetric, new: newMetric, target: context.milestoneTarget, metric: context.metric)
    return Outcome(changed: true, justReached: reached)
  }

  private func uncomplete(
    _ db: Database, hlc: HlcSession, deviceId: String
  ) throws -> Outcome {
    let id = habitId
    let existing = try Row.fetchOne(
      db,
      sql: """
        SELECT habit_id, completed_date, value, note, created_at, updated_at, version
        FROM habit_completions WHERE habit_id = ? AND completed_date = ?
        """,
      arguments: [id, date]
    )
    let snapshot: JSONValue? = existing.map { row in
      PayloadLoaders.habitCompletionPayload(
        habitId: row["habit_id"], completedDate: row["completed_date"], value: row["value"],
        note: row["note"], version: row["version"], createdAt: row["created_at"],
        updatedAt: row["updated_at"])
    }
    try db.execute(
      sql: "DELETE FROM habit_completions WHERE habit_id = ? AND completed_date = ?",
      arguments: [id, date])
    if db.changesCount > 0, let snapshot, let existing {
      let existingVersion: String = existing["version"]
      try Self.enqueueHabitCompletionDelete(
        db, hlc: hlc, deviceId: deviceId, habitId: id, completedDate: date,
        existingVersion: existingVersion, payload: snapshot)
      return Outcome(changed: true, justReached: nil)
    }
    return Outcome(changed: false, justReached: nil)
  }

  public static func enqueueHabitCompletionUpsert(
    _ db: Database, hlc: HlcSession, deviceId: String, habitId: String, completedDate: String
  ) throws {
    let payload = try PayloadLoaders.loadHabitCompletionSyncPayload(
      db, habitId: habitId, completedDate: completedDate)
    guard let payload else { return }
    try OutboxEnqueue.enqueuePayloadUpsert(
      db, entityType: EntityKind.habitCompletion.asString,
      entityId: "\(habitId):\(completedDate)", payload: payload,
      context: OutboxWriteContext(
        version: hlc.nextVersionString(), deviceId: deviceId))
  }

  public static func enqueueHabitCompletionDelete(
    _ db: Database,
    hlc: HlcSession,
    deviceId: String,
    habitId: String,
    completedDate: String,
    existingVersion: String,
    payload: JSONValue
  ) throws {
    let entityId = "\(habitId):\(completedDate)"
    let deleteVersion = try VersionFloor.mint(
      hlc: hlc, existingVersion: existingVersion,
      entityType: EntityKind.habitCompletion.asString, entityId: entityId)
    try OutboxEnqueue.enqueuePayloadDelete(
      db,
      entityType: EntityKind.habitCompletion.asString,
      entityId: entityId,
      payload: payload,
      context: OutboxWriteContext(version: deleteVersion, deviceId: deviceId))
  }

  @discardableResult
  public static func removeHabitSkipInTx(
    _ db: Database, hlc: HlcSession, deviceId: String, habitId: String, date: String
  ) throws -> Bool {
    guard
      let existing = try Row.fetchOne(
        db,
        sql: """
          SELECT version, created_at, updated_at FROM habit_skips
          WHERE habit_id = ? AND skipped_date = ?
          """,
        arguments: [habitId, date])
    else { return false }
    let existingVersion: String = existing["version"]
    let payload = PayloadLoaders.habitSkipPayload(
      habitId: habitId, skippedDate: date, version: existingVersion,
      createdAt: existing["created_at"], updatedAt: existing["updated_at"])
    try db.execute(
      sql: "DELETE FROM habit_skips WHERE habit_id = ? AND skipped_date = ?",
      arguments: [habitId, date])
    let entityId = "\(habitId):\(date)"
    let deleteVersion = try VersionFloor.mint(
      hlc: hlc, existingVersion: existingVersion,
      entityType: EntityKind.habitSkip.asString, entityId: entityId)
    try OutboxEnqueue.enqueuePayloadDelete(
      db,
      entityType: EntityKind.habitSkip.asString,
      entityId: entityId,
      payload: payload,
      context: OutboxWriteContext(version: deleteVersion, deviceId: deviceId))
    return true
  }
}
