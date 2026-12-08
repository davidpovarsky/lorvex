import Foundation

/// The existing Today provider task owns this wait; this type only decides
/// when that same task should refresh next. It does not create a clock or
/// perform provider, cache, model, or UI work.
enum TodayEnvironmentRefreshSchedule {
  static let ordinaryInterval: TimeInterval = 900

  static func sleepInterval(
    refreshedDayKey: String?,
    currentDayKey: String?,
    now: Date,
    timeZone: TimeZone?
  ) -> TimeInterval {
    guard let timeZone, let refreshedDayKey, let currentDayKey else {
      return ordinaryInterval
    }
    // A provider await may cross midnight (or a wall-clock date change).
    // Refresh that new day before starting the ordinary wait again.
    guard refreshedDayKey == currentDayKey else { return 0 }

    // The provider's civil-day key uses the Gregorian calendar in this zone.
    // Its next boundary can be 23 or 25 hours away; do not add 86,400 seconds.
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    guard let day = calendar.dateInterval(of: .day, for: now) else {
      return ordinaryInterval
    }
    return min(ordinaryInterval, max(0, day.end.timeIntervalSince(now)))
  }
}
