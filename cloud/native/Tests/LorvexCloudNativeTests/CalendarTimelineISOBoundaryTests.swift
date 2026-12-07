import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexCloudNativeCore
import XCTest

/// Public original-store reads must retain every supported ISO date when their
/// one-day SQL prefetch buffer crosses the era or four-digit-year boundary.
final class CalendarTimelineISOBoundaryTests: XCTestCase {
  private let dates = [
    "0001-01-01", "0004-02-29", "0099-12-31",
    "0999-01-01", "2000-02-29", "9999-12-31",
  ]

  private func populatedStore() throws -> LorvexStore {
    let store = try Bootstrap.store()
    try store.writer.write { db in
      for (index, date) in dates.enumerated() {
        let version = "1800000000000_0000_1111111111111111"
        try CalendarEventWriteRepo.createCalendarEvent(db, params: .init(
          id: String(format: "01966a3f-7c8b-7d4e-8f3a-%012d", index + 901),
          title: "Canonical " + date, timezone: "UTC",
          startDate: date, endDate: date, allDay: true, eventType: "event",
          seriesId: nil, recurrenceInstanceDate: nil, occurrenceState: nil,
          recurrenceGeneration: nil, recurrenceTopologyVersion: version,
          version: version, now: "2026-12-04T00:00:00Z"))
        try db.execute(sql: """
          INSERT INTO provider_calendar_events
            (provider_kind, provider_scope, provider_event_key, title,
             start_date, end_date, all_day, last_seen_at)
          VALUES ('eventkit', 'boundary-device', ?, ?, ?, ?, 1, '2026-12-04T00:00:00Z')
          """, arguments: [date, "Provider " + date, date, date])
      }
      try db.execute(sql: """
        INSERT INTO provider_scope_runtime_state
          (provider_kind, provider_scope, availability_state,
           last_refresh_success_at, last_refresh_result)
        VALUES ('eventkit', 'boundary-device', 'enabled',
                '2026-12-04T00:00:00Z', 'success')
        """)
    }
    return store
  }

  private func readState(_ store: LorvexStore) throws -> [String] {
    try store.writer.read { db in
      try String.fetchAll(db, sql:
        "SELECT key || '=' || value FROM sync_checkpoints ORDER BY key") + [
          "changes=\(try Int.fetchOne(db, sql: "SELECT total_changes()") ?? -1)",
          "outbox=\(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox") ?? -1)",
          "canonical=\(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM calendar_events") ?? -1)",
          "provider=\(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM provider_calendar_events") ?? -1)",
        ]
    }
  }

  func testCanonicalTimelineRetainsFullISOEnvelopeAndExactBoundaryDays() throws {
    let store = try populatedStore(), before = try readState(store)
    let full = try store.writer.read { db in
      try CalendarTimelineQueries.getCalendarTimeline(db,
        from: "0001-01-01", to: "9999-12-31", accessMode: .off, anchorTimezone: "UTC")
    }
    XCTAssertEqual(full.map { $0.startDate.asString }, dates)
    XCTAssertTrue(full.allSatisfy { $0.source == .canonical })
    for date in dates {
      let exact = try store.writer.read { db in
        try CalendarTimelineQueries.getCalendarTimeline(db,
          from: date, to: date, accessMode: .off, anchorTimezone: "UTC")
      }
      XCTAssertEqual(exact.map { $0.startDate.asString }, [date], date)
    }
    XCTAssertEqual(try readState(store), before)
  }

  func testProviderTimelineUsesTheSameRepresentableSQLBounds() throws {
    let store = try populatedStore(), before = try readState(store)
    let full = try store.writer.read { db in
      try CalendarTimelineQueries.getCalendarTimeline(db,
        from: "0001-01-01", to: "9999-12-31", accessMode: .fullDetails, anchorTimezone: "UTC")
    }
    XCTAssertEqual(full.filter { $0.source == .provider }.map { $0.startDate.asString }, dates)
    for date in dates {
      let exact = try store.writer.read { db in
        try CalendarTimelineQueries.getCalendarTimeline(db,
          from: date, to: date, accessMode: .fullDetails, anchorTimezone: "UTC")
      }
      XCTAssertEqual(exact.filter { $0.source == .provider }.map { $0.startDate.asString }, [date], date)
    }
    XCTAssertEqual(try readState(store), before)
  }

  func testOneOffProviderKeysRetainBothISOEndpointsWithoutWrites() throws {
    let store = try populatedStore(), before = try readState(store)
    for excludingPrecise in [false, true] {
      let full = try store.writer.read { db in
        try CalendarTimelineQueries.oneOffProviderEventKeysShown(db,
          providerKind: "eventkit", providerScope: "boundary-device",
          from: "0001-01-01", to: "9999-12-31", anchorTimezone: "UTC",
          excludingPreciseOccurrences: excludingPrecise)
      }
      XCTAssertEqual(full, Set(dates))
      for date in dates {
        let exact = try store.writer.read { db in
          try CalendarTimelineQueries.oneOffProviderEventKeysShown(db,
            providerKind: "eventkit", providerScope: "boundary-device",
            from: date, to: date, anchorTimezone: "UTC",
            excludingPreciseOccurrences: excludingPrecise)
        }
        XCTAssertEqual(exact, Set([date]), date)
      }
    }
    XCTAssertEqual(try readState(store), before)
  }
}
