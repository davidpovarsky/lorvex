import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import XCTest

@testable import LorvexCore

/// These public-service fixtures also run against the preserved original product.
/// They do not call the extracted command or substitute a second habit engine.
final class SwiftLorvexCoreServiceHabitSharedCommandTests: XCTestCase {
  private let day = "2026-11-23"
  private let priorDay = "2026-11-22"
  private let created = "2026-11-01T00:00:00.000Z"
  private let updated = "2026-11-02T00:00:00.000Z"
  private let floor = "9000000000000_0000_aaaaaaaaaaaaaaaa"
  private let authoredNote = "שָׁלוֹם · العربية · 東京 🧭 e\u{0301}"

  private struct Counts: Equatable {
    let outbox: Int
    let changelog: Int
  }

  private final class ClockTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ value: String) {
      lock.lock()
      defer { lock.unlock() }
      values.append(value)
    }
    func snapshot() -> [String] {
      lock.lock()
      defer { lock.unlock() }
      return values
    }
  }

  private func makeService() throws -> SwiftLorvexCoreService {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    let schema = try String(
      contentsOf: root.appendingPathComponent("schema/schema.sql"),
      encoding: .utf8)
    let service = SwiftLorvexCoreService(
      store: try LorvexStore.openInMemory(
        schemaSQL: schema, migrations: try SwiftLorvexCoreService.resolveSchemaMigrations()))
    try service.write { db in
      try SyncCheckpoints.set(
        db, key: SyncCheckpoints.keyDeviceId,
        value: "habit-original-shared-command-fixture")
    }
    return service
  }

  private func counts(_ service: SwiftLorvexCoreService) throws -> Counts {
    try service.read { db in
      Counts(
        outbox: try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox") ?? 0,
        changelog: try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM ai_changelog") ?? 0)
    }
  }

  private func seed(
    _ service: SwiftLorvexCoreService, id: String, value: Int64,
    skips: [String] = []
  ) throws {
    try service.write {
      [
        day = self.day, authoredNote = self.authoredNote, floor = self.floor,
        created = self.created, updated = self.updated
      ] db in
      try db.execute(
        sql: """
          INSERT INTO habit_completions
            (habit_id, completed_date, value, note, version, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?)
          """, arguments: [id, day, value, authoredNote, floor, created, updated])
      for date in skips {
        try db.execute(
          sql: """
            INSERT INTO habit_skips
              (habit_id, skipped_date, version, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?)
            """, arguments: [id, date, floor, created, updated])
      }
      try db.execute(sql: "DELETE FROM sync_outbox")
      try db.execute(sql: "DELETE FROM ai_changelog")
    }
  }

  private func completion(
    _ service: SwiftLorvexCoreService, id: String
  ) throws -> JSONValue? {
    try service.read { [day = self.day] db in
      try PayloadLoaders.loadHabitCompletionSyncPayload(db, habitId: id, completedDate: day)
    }
  }

  private func object(_ value: JSONValue?) throws -> [String: JSONValue] {
    guard case .object(let result)? = value else {
      throw NSError(domain: "HabitSharedCommandFixture", code: 1)
    }
    return result
  }

  private func skipDates(_ service: SwiftLorvexCoreService, id: String) throws -> [String] {
    try service.read { db in
      try String.fetchAll(
        db,
        sql: "SELECT skipped_date FROM habit_skips WHERE habit_id = ? ORDER BY skipped_date",
        arguments: [id])
    }
  }

  func testPartialCompletionKeepsMetadataAndDeletesOnlySameDaySkip() async throws {
    let service = try makeService()
    let habit = try await service.createHabit(
      name: "Partial authored habit", cue: nil, icon: nil, color: nil, targetCount: 3,
      cadence: .daily)
    try seed(service, id: habit.id, value: 2, skips: [day, priorDay])

    let response = try await service.completeHabit(id: habit.id, date: day)
    XCTAssertEqual(response.habits.first { $0.id == habit.id }?.completionsToday, 3)
    let row = try object(completion(service, id: habit.id))
    XCTAssertEqual(row["value"], .int(3))
    XCTAssertEqual(row["created_at"], .string(created))
    guard case .string(let note)? = row["note"] else { return XCTFail("missing authored note") }
    XCTAssertEqual(Array(note.utf8), Array(authoredNote.utf8))
    XCTAssertEqual(try skipDates(service, id: habit.id), [priorDay])
    let emitted = try service.pendingOutbound().map(\.envelope)
    let upsert = try XCTUnwrap(emitted.first { $0.entityType == .habitCompletion })
    let deletion = try XCTUnwrap(emitted.first { $0.entityType == .habitSkip })
    XCTAssertEqual(deletion.operation, .delete)
    XCTAssertEqual(deletion.entityId, "\(habit.id):\(day)")
    XCTAssertGreaterThan(upsert.version, try Hlc.parseCanonical(floor))
    XCTAssertGreaterThan(deletion.version, upsert.version)
    XCTAssertEqual(try object(JSONValue.parse(upsert.payload))["note"], .string(authoredNote))
    XCTAssertEqual(try counts(service).changelog, 1)
  }

  func testAtTargetNoopKeepsInconsistentSkipAndMutationCounts() async throws {
    let service = try makeService()
    let habit = try await service.createHabit(
      name: "Already met habit", cue: nil, icon: nil, color: nil, targetCount: 3,
      cadence: .daily)
    try seed(service, id: habit.id, value: 3, skips: [day])
    let before = try completion(service, id: habit.id)
    let beforeCounts = try counts(service)

    _ = try await service.completeHabit(id: habit.id, date: day)

    XCTAssertEqual(try completion(service, id: habit.id), before)
    XCTAssertEqual(try counts(service), beforeCounts)
    XCTAssertEqual(try skipDates(service, id: habit.id), [day])
  }

  func testAboveTargetValueKeepsEarnedCreditAndAuthoredMetadata() async throws {
    let service = try makeService()
    let habit = try await service.createHabit(
      name: "Reduced target habit", cue: nil, icon: nil, color: nil, targetCount: 3,
      cadence: .daily)
    try seed(service, id: habit.id, value: 5)

    let before = try completion(service, id: habit.id)
    let beforeCounts = try counts(service)

    _ = try await service.completeHabit(id: habit.id, date: day)

    XCTAssertEqual(try completion(service, id: habit.id), before)
    XCTAssertEqual(try counts(service), beforeCounts)
    let row = try object(completion(service, id: habit.id))
    XCTAssertEqual(row["value"], .int(5))
    XCTAssertEqual(row["note"], .string(authoredNote))
    XCTAssertEqual(row["created_at"], .string(created))
  }

  func testUncompletePublishesFullPriorPayloadAndKeepsSkip() async throws {
    let service = try makeService()
    let habit = try await service.createHabit(
      name: "Full delete snapshot", cue: nil, icon: nil, color: nil, targetCount: 3,
      cadence: .daily)
    try seed(service, id: habit.id, value: 2, skips: [day, priorDay])
    let before = try XCTUnwrap(completion(service, id: habit.id))

    _ = try await service.uncompleteHabit(id: habit.id, date: day)

    XCTAssertNil(try completion(service, id: habit.id))
    XCTAssertEqual(try skipDates(service, id: habit.id), [priorDay, day])
    let deletion = try XCTUnwrap(
      service.pendingOutbound().first {
        $0.envelope.entityType == .habitCompletion
      }?.envelope)
    XCTAssertEqual(deletion.operation, .delete)
    XCTAssertEqual(JSONValue.parse(deletion.payload), before)
    XCTAssertGreaterThan(deletion.version, try Hlc.parseCanonical(floor))
    XCTAssertFalse(try service.pendingOutbound().contains { $0.envelope.entityType == .habitSkip })
    XCTAssertEqual(try counts(service).changelog, 1)
  }

  func testAbsentUncompleteAndOriginalGuardPrecedence() async throws {
    let service = try makeService()
    let habit = try await service.createHabit(
      name: "Guarded habit", cue: nil, icon: nil, color: nil, targetCount: 1,
      cadence: .daily)
    let before = try counts(service)
    _ = try await service.uncompleteHabit(id: habit.id, date: day)
    XCTAssertEqual(try counts(service), before)

    do {
      _ = try await service.uncompleteHabit(id: "missing", date: "2026-1-1")
      XCTFail("noncanonical date must fail before habit lookup")
    } catch let error as LorvexCoreError {
      guard case .validation(let field, _) = error else { return XCTFail("\(error)") }
      XCTAssertEqual(field, "date")
    }
    do {
      _ = try await service.uncompleteHabit(id: "missing", date: day)
      XCTFail("missing habit must remain typed notFound")
    } catch let error as LorvexCoreError {
      guard case .notFound(.habit, let id) = error else { return XCTFail("\(error)") }
      XCTAssertEqual(id, "missing")
    }
    try service.write { db in
      try db.execute(sql: "UPDATE habits SET archived = 1 WHERE id = ?", arguments: [habit.id])
    }
    do {
      _ = try await service.uncompleteHabit(id: habit.id, date: day)
      XCTFail("archived guard must precede absent-completion no-op")
    } catch let error as LorvexCoreError {
      guard case .validation(let field, let message) = error else { return XCTFail("\(error)") }
      XCTAssertEqual(field, "id")
      XCTAssertEqual(
        message,
        "Habit 'Guarded habit' is archived. Restore it before changing its check-ins or skipped days.")
    }
    // The reused deserializer guards preserve the original app error type too.
    XCTAssertThrowsError(try SwiftLorvexHabitDeserializers.validatedWeekdays([7])) { error in
      guard let core = error as? LorvexCoreError,
        case .unsupportedOperation(let message) = core
      else {
        return XCTFail("\(error)")
      }
      XCTAssertEqual(message, "weekdays entries must be integers 0 (Mon) … 6 (Sun); got 7.")
    }
    XCTAssertThrowsError(try SwiftLorvexHabitDeserializers.validateDayOfMonth(32)) { error in
      guard let core = error as? LorvexCoreError,
        case .unsupportedOperation(let message) = core
      else {
        return XCTFail("\(error)")
      }
      XCTAssertEqual(message, "day_of_month must be between 1 and 31; got 32.")
    }
    XCTAssertEqual(try counts(service), before)
  }

  func testLateSkipFailureRollsBackSQLAndRecordsOriginalClockBehavior() async throws {
    let service = try makeService()
    let habit = try await service.createHabit(
      name: "Atomic habit failure", cue: nil, icon: nil, color: nil, targetCount: 3,
      cadence: .daily)
    try seed(service, id: habit.id, value: 2, skips: [day])
    let trace = ClockTrace()
    let (_, clock) = try service.writeState()
    let beforeNormal = clock.generate()
    let beforeRow = try completion(service, id: habit.id)
    let beforeCounts = try counts(service)
    let checkpointKeys = [clock.normalHighWaterKey, clock.detachedHighWaterKey]
    let beforeCheckpoints = try service.read { db in
      try checkpointKeys.map { try SyncCheckpoints.get(db, key: $0) }
    }
    try service.write { db in
      db.add(
        function: DatabaseFunction("habit_shared_capture", argumentCount: 1, pure: false) {
          arguments in
          if let raw = String.fromDatabaseValue(arguments[0]) { trace.append(raw) }
          return 0
        })
      try db.execute(
        sql: """
          CREATE TEMP TRIGGER habit_shared_fail_skip BEFORE DELETE ON habit_skips
          BEGIN
            SELECT habit_shared_capture((
              SELECT version FROM sync_outbox WHERE entity_type = 'habit_completion'
              ORDER BY id DESC LIMIT 1));
            SELECT RAISE(ABORT, 'synthetic_habit_skip_failure');
          END;
          """)
    }

    do {
      _ = try await service.completeHabit(id: habit.id, date: day)
      XCTFail("late skip failure must abort the entire completion")
    } catch let error as LorvexCoreError {
      // The original public write surface maps SQLite constraints to this error.
      guard case .validation(let field, let message) = error else { return XCTFail("\(error)") }
      XCTAssertEqual(field, "stored_data")
      XCTAssertEqual(
        message,
        "The change was refused because it would break a rule on the stored data, and "
          + "nothing was changed. Check the values that were sent; if they look right, this is a "
          + "bug in Lorvex.")
    }

    XCTAssertEqual(try completion(service, id: habit.id), beforeRow)
    XCTAssertEqual(try counts(service), beforeCounts)
    XCTAssertEqual(try skipDates(service, id: habit.id), [day])
    let afterCheckpoints = try service.read { db in
      try checkpointKeys.map { try SyncCheckpoints.get(db, key: $0) }
    }
    XCTAssertEqual(afterCheckpoints, beforeCheckpoints)
    let failed = try XCTUnwrap(trace.snapshot().last)
    XCTAssertGreaterThan(try Hlc.parseCanonical(failed), try Hlc.parseCanonical(floor))
    let afterNormal = clock.generate()
    XCTAssertGreaterThan(afterNormal, beforeNormal)
    // SQL rollback does not imply rewind of the mutable normal clock. Capture
    // the actual failed and recovered detached stamps for baseline comparison.
    try service.write { db in
      try db.execute(sql: "DROP TRIGGER habit_shared_fail_skip")
    }
    _ = try await service.completeHabit(id: habit.id, date: day)
    let recovered = try XCTUnwrap(
      service.pendingOutbound().first {
        $0.envelope.entityType == .habitCompletion
      }?.envelope.version.description)
    XCTAssertGreaterThan(try Hlc.parseCanonical(recovered), try Hlc.parseCanonical(floor))
    let observation: [String: String] = [
      "failed": failed, "recovered": recovered, "floor": floor,
      "normalAdvanced": String(afterNormal > beforeNormal),
      "sameDetachedStampAfterRollback": String(failed == recovered),
    ]
    let bytes = try JSONSerialization.data(withJSONObject: observation, options: [.sortedKeys])
    print("HABIT_SHARED_HLC_TRACE " + String(decoding: bytes, as: UTF8.self))
    XCTAssertEqual(try object(completion(service, id: habit.id))["value"], .int(3))
    XCTAssertTrue(try skipDates(service, id: habit.id).isEmpty)
  }
}
