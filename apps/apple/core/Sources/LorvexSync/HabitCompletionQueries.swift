import Foundation
import GRDB
import LorvexDomain

/// Shared habit reads and guard rules used by the app and canonical commands.
public enum HabitCompletionQueries {
  public static let habitRowColumns =
    "id, name, icon, color, cue, frequency_type, per_period_target, day_of_month, "
    + "target_count, milestone_target, archived, position, created_at"

  public static func habitColumnRow(_ db: Database, id: String) throws -> Row? {
    try Row.fetchOne(
      db,
      sql: "SELECT \(habitRowColumns) FROM habits WHERE id = ?",
      arguments: [id])
  }

  public static func loadHabitWeekdayInts(_ db: Database, habitId: String) throws -> [Int] {
    try Int64.fetchAll(
      db, sql: "SELECT weekday FROM habit_weekdays WHERE habit_id = ? ORDER BY weekday ASC",
      arguments: [habitId]
    ).map { Int($0) }
  }

  public static func habitMilestoneMetricValue(
    _ db: Database, habitId: String, metric: HabitMilestoneMetric, cadence: HabitCadence,
    targetCount: Int64, totalCompletions: Int, today: String
  ) throws -> Int {
    switch metric {
    case .count:
      return totalCompletions
    case .streak:
      let dateStrings = try habitMetCompletionDates(
        db, habitId: habitId, cadence: cadence,
        targetCount: targetCount, through: today)
      let dates = dateStrings.compactMap { lorvexDate($0) }
      let excused = try habitExcusedDates(
        db, habitId: habitId, cadence: cadence, through: today
      ).compactMap { lorvexDate($0) }
      let todayDate =
        lorvexDate(today) ?? LorvexDate(ymd: IsoDate.YMD(year: 1970, month: 1, day: 1))
      let streak = computeHabitCurrentStreak(
        dates: dates, today: todayDate,
        frequency: HabitStreakFrequency.fromWireString(cadence.toFields().frequencyType),
        targetCount: habitRequiredMetDaysPerStreakPeriod(cadence), excused: excused)
      return Int(streak)
    }
  }

  public static func habitTotalCompletions(_ db: Database, id: String) throws -> Int {
    try Int.fetchOne(
      db, sql: "SELECT COALESCE(SUM(value), 0) FROM habit_completions WHERE habit_id = ?",
      arguments: [id]) ?? 0
  }

  public static func habitMetCompletionDates(
    _ db: Database, habitId: String, cadence: HabitCadence,
    targetCount: Int64, through today: String
  ) throws -> [String] {
    let candidates = try String.fetchAll(
      db,
      sql: """
        SELECT completed_date FROM habit_completions
        WHERE habit_id = ? AND value >= ? AND completed_date <= ?
        """,
      arguments: [habitId, targetCount, today])
    return candidates.filter { raw in
      guard let date = lorvexDate(raw) else { return false }
      return isHabitScheduledOnDay(cadence, date)
    }
  }

  public static func habitSkipDates(
    _ db: Database, habitId: String, from: String, through: String
  ) throws -> [String] {
    try String.fetchAll(
      db,
      sql: """
        SELECT s.skipped_date FROM habit_skips s
        WHERE s.habit_id = ?1 AND s.skipped_date >= ?2 AND s.skipped_date <= ?3
          AND NOT EXISTS (
            SELECT 1 FROM habit_completions c
            WHERE c.habit_id = s.habit_id AND c.completed_date = s.skipped_date
              AND c.value > 0)
        ORDER BY s.skipped_date ASC
        """,
      arguments: [habitId, from, through])
  }

  public static func habitExcusedDates(
    _ db: Database, habitId: String, cadence: HabitCadence,
    from: String? = nil, through today: String
  ) throws -> [String] {
    switch cadence {
    case .daily, .weekly: break
    case .monthly, .timesPerWeek: return []
    }
    return try habitSkipDates(
      db, habitId: habitId, from: from ?? "0000-01-01", through: today
    ).filter { raw in
      guard let date = lorvexDate(raw) else { return false }
      return isHabitScheduledOnDay(cadence, date)
    }
  }

  public static func lorvexDate(_ ymd: String) -> LorvexDate? {
    if case .success(let d) = LorvexDate.parse(ymd) { return d }
    return nil
  }

  public struct HabitMilestoneContext {
    public let cadence: HabitCadence
    public let targetCount: Int64
    public let milestoneTarget: Int?
    public let metric: HabitMilestoneMetric

    public init(
      cadence: HabitCadence, targetCount: Int64,
      milestoneTarget: Int?, metric: HabitMilestoneMetric
    ) {
      self.cadence = cadence
      self.targetCount = targetCount
      self.milestoneTarget = milestoneTarget
      self.metric = metric
    }
  }

  public static func habitMilestoneContext(
    _ db: Database, id: String, row: Row
  ) throws -> HabitMilestoneContext {
    let weekdays = try loadHabitWeekdayInts(db, habitId: id)
    let cadence = try Self.cadence(
      frequencyType: row["frequency_type"], weekdays: weekdays,
      perPeriodTarget: row["per_period_target"] as Int64,
      dayOfMonth: (row["day_of_month"] as Int64?).map { Int($0) })
    return HabitMilestoneContext(
      cadence: cadence,
      targetCount: row["target_count"] as Int64,
      milestoneTarget: (row["milestone_target"] as Int64?).map { Int($0) },
      metric: habitMilestoneMetric(for: cadence))
  }

  public static func validateCompletionDate(_ date: String) throws {
    if case .failure(let error) = IsoDate.parseIsoDate(date) {
      throw HabitCompletionError.invalidDate(error.description)
    }
  }

  public static func activeHabitRow(_ db: Database, id: String) throws -> Row {
    guard let row = try habitColumnRow(db, id: id) else {
      throw HabitCompletionError.habitNotFound(id)
    }
    let archived: Int64 = row["archived"]
    guard archived == 0 else {
      let name: String = row["name"]
      throw HabitCompletionError.archivedHabit(name)
    }
    return row
  }

  public static func validatedWeekdays(_ weekdays: [Int]?) throws -> [WeekDay]? {
    guard let weekdays else { return nil }
    return try weekdays.map { raw in
      guard let day = WeekDay(rawValue: raw) else {
        throw HabitCompletionError.invalidWeekday(raw)
      }
      return day
    }
  }

  public static func validateDayOfMonth(_ day: Int?) throws {
    guard let day else { return }
    guard (1...31).contains(day) else {
      throw HabitCompletionError.invalidDayOfMonth(day)
    }
  }

  public static func cadence(
    frequencyType: String, weekdays: [Int], perPeriodTarget: Int64, dayOfMonth: Int?
  ) throws -> HabitCadence {
    let days = try validatedWeekdays(weekdays)
    try validateDayOfMonth(dayOfMonth)
    return try HabitCadence.fromFields(
      HabitFrequencyFields(
        frequencyType: frequencyType, weekdays: days, perPeriodTarget: perPeriodTarget,
        dayOfMonth: dayOfMonth))
  }
}
