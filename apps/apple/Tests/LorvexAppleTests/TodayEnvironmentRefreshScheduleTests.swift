import Foundation
import XCTest
import ZmanimSolarCore
@testable import LorvexTodayEnvironment

final class TodayEnvironmentRefreshScheduleTests: XCTestCase {
  func testOrdinarySameDayRefreshKeepsFifteenMinutes() throws {
    XCTAssertEqual(try interval(
      started: "2026-12-08T10:00:00.000Z",
      completed: "2026-12-08T10:00:02.000Z",
      zone: "Asia/Jerusalem"), 900)
  }

  func testCityMidnightShortensOnlyTheLastWait() throws {
    XCTAssertEqual(try interval(
      started: "2026-12-08T21:59:40.000Z",
      completed: "2026-12-08T21:59:45.000Z",
      zone: "Asia/Jerusalem"), 15, accuracy: 0.000_001)
  }

  func testFractionalLastSecondIsNotRoundedPastMidnight() throws {
    XCTAssertEqual(try interval(
      started: "2026-12-08T23:59:59.000Z",
      completed: "2026-12-08T23:59:59.750Z",
      zone: "UTC"), 0.25, accuracy: 0.000_001)
  }

  func testSpringForwardUsesTheTwentyThreeHourCivilDay() throws {
    XCTAssertEqual(try interval(
      started: "2026-03-09T03:59:20.000Z",
      completed: "2026-03-09T03:59:30.000Z",
      zone: "America/New_York"), 30, accuracy: 0.000_001)
  }

  func testFallBackUsesTheTwentyFiveHourCivilDay() throws {
    XCTAssertEqual(try interval(
      started: "2026-11-02T04:59:20.000Z",
      completed: "2026-11-02T04:59:30.000Z",
      zone: "America/New_York"), 30, accuracy: 0.000_001)
  }

  func testProviderAwaitAcrossCityMidnightRefreshesImmediately() throws {
    XCTAssertEqual(try interval(
      started: "2026-12-08T21:59:59.000Z",
      completed: "2026-12-08T22:00:03.000Z",
      zone: "Asia/Jerusalem"), 0)
  }

  func testClockChangeToAnEarlierCityDayRefreshesImmediately() throws {
    XCTAssertEqual(try interval(
      started: "2026-12-08T22:00:03.000Z",
      completed: "2026-12-08T21:59:59.000Z",
      zone: "Asia/Jerusalem"), 0)
  }

  func testNoSelectedCityKeepsTheOriginalWait() throws {
    XCTAssertEqual(TodayEnvironmentRefreshSchedule.sleepInterval(
      refreshedDayKey: nil, currentDayKey: nil,
      now: try instant("2026-12-08T23:59:59.750Z"), timeZone: nil), 900)
  }

  func testSelectedCityBoundaryDoesNotUseTheDeviceDay() throws {
    // Tokyo is reaching midnight while this absolute instant is 14:59 UTC.
    XCTAssertEqual(try interval(
      started: "2026-12-08T14:59:30.000Z",
      completed: "2026-12-08T14:59:40.000Z",
      zone: "Asia/Tokyo"), 20, accuracy: 0.000_001)
  }

  func testAnAlreadyRefreshedNewDayDoesNotCreateAZeroWaitLoop() throws {
    XCTAssertEqual(try interval(
      started: "2026-12-08T22:00:00.000Z",
      completed: "2026-12-08T22:00:00.000Z",
      zone: "Asia/Jerusalem"), 900)
  }

  private func interval(started: String, completed: String, zone: String) throws -> TimeInterval {
    let requestedAt = try instant(started)
    let completedAt = try instant(completed)
    let timeZone = try XCTUnwrap(TimeZone(identifier: zone))
    // Use the original pinned provider's civil-day key, not a test replacement.
    return TodayEnvironmentRefreshSchedule.sleepInterval(
      refreshedDayKey: HebcalDayTransport.dateKey(requestedAt, timeZone: timeZone),
      currentDayKey: HebcalDayTransport.dateKey(completedAt, timeZone: timeZone),
      now: completedAt, timeZone: timeZone)
  }

  private func instant(_ value: String) throws -> Date {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return try XCTUnwrap(formatter.date(from: value))
  }
}
