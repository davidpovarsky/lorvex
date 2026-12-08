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
    // Baseline seam: the original task always waits 900 seconds after refresh.
    ordinaryInterval
  }
}
