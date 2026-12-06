import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexWorkflow
import XCTest
import LorvexCloudNativeCore

public final class CachedHydrationStatementTests: XCTestCase {
  private let first = "019ad4b2-0000-7000-8000-000000000011"
  private let second = "019ad4b2-0000-7000-8000-000000000012"
  private let lower = "019ad4b2-0000-7000-8000-000000000010"
  private let now = "2026-11-27T00:00:00.000Z"
  private let version = "1795000000000_0001_abcdabcdabcdabcd"
  private let newer = "1795000000000_0002_abcdabcdabcdabcd"
  private enum Probe: Error { case rollback }

  private func populatedStore() throws -> LorvexStore {
    let store = try Bootstrap.store()
    let clock = HlcSession(handle: try NativeClock(deviceId: "statement-fixture",
      date: Date(timeIntervalSince1970: 1_795_000_000)))
    try store.writer.write { db in
      try SyncCheckpoints.set(db, key: SyncCheckpoints.keyDeviceId, value: "statement-fixture")
      try PreferenceRepo.setPreference(db, key: PreferenceKeys.prefTimezone,
        value: "\"UTC\"", version: clock.nextVersionString(), now: now)
      for id in [first, second] {
        _ = try TaskCreate.createTask(db, hlc: clock,
          input: CreateTaskInput(id: id, task: .init(title: id)))
      }
    }
    return store
  }

  private func shadow(_ id: String, _ clock: String, _ payload: String) -> PayloadShadow.Row {
    .init(entityType: .task, entityID: id, baseVersion: clock,
      payloadSchemaVersion: 5, rawPayloadJSON: payload,
      sourceDeviceID: "statement-fixture", updatedAt: now)
  }

  public func testReadStatementsRebindObserveWritesAndRollbackWithoutStaleRows() throws {
    let store = try populatedStore()
    try store.writer.write { db in
      XCTAssertNil(try PayloadShadow.getShadow(db, entityType: "task", entityID: first))
      XCTAssertNil(try Tombstone.getTombstone(db, entityType: "tag", entityId: first))
      XCTAssertNil(try EntityRedirect.get(db, sourceType: "tag", sourceId: second))
      try PayloadShadow.restoreShadow(db, row: shadow(first, version, "{\"future\":1}"))
      try PayloadShadow.restoreShadow(db, row: shadow(second, version, "{\"future\":2}"))
      try Tombstone.createTombstone(db, entityType: "tag", entityId: first,
        version: version, deletedAt: now)
      try db.execute(sql: """
        INSERT INTO sync_entity_redirects(source_type, source_id, target_id, version, created_at)
        VALUES('tag', ?, ?, ?, ?)
        """, arguments: [second, first, version, now])
      for _ in 0..<3 {
        XCTAssertEqual(try PayloadShadow.getShadow(db, entityType: "task", entityID: second)?.rawPayloadJSON,
          "{\"future\":2}")
        XCTAssertEqual(try PayloadShadow.getShadow(db, entityType: "task", entityID: first)?.rawPayloadJSON,
          "{\"future\":1}")
        XCTAssertNil(try PayloadShadow.getShadow(db, entityType: "tag", entityID: first))
        XCTAssertEqual(try Tombstone.getTombstone(db, entityType: "tag", entityId: first)?.version, version)
        XCTAssertNil(try Tombstone.getTombstone(db, entityType: "task", entityId: first))
        XCTAssertEqual(try EntityRedirect.get(db, sourceType: "tag", sourceId: second)?.targetId, first)
        XCTAssertNil(try EntityRedirect.get(db, sourceType: "habit", sourceId: second))
      }
    }
    XCTAssertThrowsError(try store.writer.write { db in
      try PayloadShadow.restoreShadow(db, row: shadow(first, newer, "{\"future\":3}"))
      try Tombstone.createTombstone(db, entityType: "tag", entityId: first,
        version: newer, deletedAt: now)
      try db.execute(sql: "UPDATE sync_entity_redirects SET target_id = ? WHERE source_type = 'tag' AND source_id = ?",
        arguments: [lower, second])
      XCTAssertEqual(try PayloadShadow.getShadow(db, entityType: "task", entityID: first)?.baseVersion, newer)
      XCTAssertEqual(try Tombstone.getTombstone(db, entityType: "tag", entityId: first)?.version, newer)
      XCTAssertEqual(try EntityRedirect.get(db, sourceType: "tag", sourceId: second)?.targetId, lower)
      throw Probe.rollback
    })
    try store.writer.read { db in
      XCTAssertEqual(try PayloadShadow.getShadow(db, entityType: "task", entityID: first)?.baseVersion, version)
      XCTAssertEqual(try Tombstone.getTombstone(db, entityType: "tag", entityId: first)?.version, version)
      XCTAssertEqual(try EntityRedirect.get(db, sourceType: "tag", sourceId: second)?.targetId, first)
    }
  }

  public func testRecurrenceStatementsRebindClearAndRecoverAfterConstraintFailure() throws {
    let store = try populatedStore()
    try store.writer.write { db in
      try RecurrenceExceptionsRepo.replaceTaskExceptions(db, taskId: first,
        dates: ["2026-12-06", "2026-12-05", "2026-12-06"])
      try RecurrenceExceptionsRepo.replaceTaskExceptions(db, taskId: second, dates: ["2026-12-07"])
      try RecurrenceExceptionsRepo.replaceTaskExceptions(db, taskId: first, dates: ["2026-12-08"])
      XCTAssertEqual(try RecurrenceExceptionsRepo.loadTaskExceptionDates(db, taskId: first), ["2026-12-08"])
      XCTAssertEqual(try RecurrenceExceptionsRepo.loadTaskExceptionDates(db, taskId: second), ["2026-12-07"])
      XCTAssertThrowsError(try RecurrenceExceptionsRepo.replaceTaskExceptions(db, taskId: first,
        dates: ["2026-99-99"]))
      XCTAssertEqual(try RecurrenceExceptionsRepo.loadTaskExceptionDates(db, taskId: first), ["2026-12-08"])
      XCTAssertThrowsError(try RecurrenceExceptionsRepo.replaceTaskExceptions(db, taskId: lower,
        dates: ["2026-12-09"])) { error in
        XCTAssertEqual((error as? DatabaseError)?.resultCode, .SQLITE_CONSTRAINT)
      }
      // The same prepared INSERT must be usable after GRDB evicts a failed statement.
      try RecurrenceExceptionsRepo.replaceTaskExceptions(db, taskId: second, dates: ["2026-12-10"])
      try RecurrenceExceptionsRepo.replaceTaskExceptions(db, taskId: first, dates: [])
      XCTAssertEqual(try RecurrenceExceptionsRepo.loadTaskExceptionDates(db, taskId: first), [])
      XCTAssertEqual(try RecurrenceExceptionsRepo.loadTaskExceptionDates(db, taskId: second), ["2026-12-10"])
    }
    XCTAssertThrowsError(try store.writer.write { db in
      try RecurrenceExceptionsRepo.replaceTaskExceptions(db, taskId: second, dates: ["2026-12-11"])
      throw Probe.rollback
    })
    try store.writer.read { db in
      XCTAssertEqual(try RecurrenceExceptionsRepo.loadTaskExceptionDates(db, taskId: second), ["2026-12-10"])
    }
  }

  public func testOriginalApplyReadsCurrentVersionsAndForeignKeysOnRepeatedStatements() throws {
    let source = try populatedStore()
    let tasks = try source.writer.write { db in
      _ = try Outbox.enqueueAllLiveForFullResync(db)
      return try Outbox.getPending(db).filter { $0.envelope.entityType == .task }.map(\.envelope)
    }
    let store = try Bootstrap.store()
    let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())
    try store.writer.write { db in
      try SyncCheckpoints.set(db, key: SyncCheckpoints.keyDeviceId, value: "receiver")
      for envelope in tasks { XCTAssertEqual(try Apply.applyEnvelope(db, registry: registry, envelope: envelope), .applied) }
      for envelope in tasks.reversed() {
        guard case .skipped = try Apply.applyEnvelope(db, registry: registry, envelope: envelope) else {
          return XCTFail("Repeated envelope must observe the previously inserted version")
        }
      }
      var update = try XCTUnwrap(tasks.first)
      let next = try Hlc(physicalMs: update.version.physicalMs + 1, counter: 0,
        deviceSuffix: update.version.deviceSuffix)
      var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(update.payload.utf8)) as? [String: Any])
      payload["title"] = "Updated through original Apply"
      for key in ["version", "content_version", "schedule_version", "lifecycle_version", "archive_version"] {
        payload[key] = next.description
      }
      update.version = next
      update.payload = String(decoding: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), as: UTF8.self)
      XCTAssertEqual(try Apply.applyEnvelope(db, registry: registry, envelope: update), .applied)
      XCTAssertEqual(try String.fetchOne(db, sql: "SELECT title FROM tasks WHERE id = ?", arguments: [update.entityId]),
        "Updated through original Apply")
      // A different missing FK must be looked up with fresh bound arguments.
      payload["list_id"] = lower
      payload["id"] = lower
      update.entityId = lower
      update.payload = String(decoding: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), as: UTF8.self)
      guard case .deferred(.missingDependency(.list, let missing)) =
        try Apply.applyEnvelope(db, registry: registry, envelope: update) else {
        return XCTFail("Unknown list must retain the original missing-dependency outcome")
      }
      XCTAssertEqual(missing, lower)
    }
  }

  public func testSeparateDatabaseConnectionsDoNotShareStatementResults() throws {
    let left = try Bootstrap.store(), right = try Bootstrap.store()
    for (store, value) in [(left, "left"), (right, "right")] {
      try store.writer.write { db in
        try PayloadShadow.restoreShadow(db, row: shadow(first, version, "{\"future\":\"\(value)\"}"))
        try Tombstone.createTombstone(db, entityType: "tag", entityId: first,
          version: value == "left" ? version : newer, deletedAt: now)
      }
    }
    for _ in 0..<3 {
      for (store, value) in [(left, "left"), (right, "right")] {
        try store.writer.read { db in
          XCTAssertEqual(try PayloadShadow.getShadow(db, entityType: "task", entityID: first)?.rawPayloadJSON,
            "{\"future\":\"\(value)\"}")
          XCTAssertEqual(try Tombstone.getTombstone(db, entityType: "tag", entityId: first)?.version,
            value == "left" ? version : newer)
        }
      }
    }
  }


  public func testDeviceIdentityChecksUseCurrentTransactionAcrossRotationAndRollback() throws {
    let source = try populatedStore()
    let envelope = try source.writer.write { db in
      _ = try Outbox.enqueueAllLiveForFullResync(db)
      return try XCTUnwrap(try Outbox.getPending(db).map(\.envelope).first {
        $0.entityType == .task && $0.entityId == first
      })
    }
    let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())
    let left = try Bootstrap.store(), right = try Bootstrap.store()
    for store in [left, right, left] {
      try store.writer.write { db in
        // Same-id echo and a remote transport wrapper are not collisions.
        try SyncCheckpoints.set(db, key: SyncCheckpoints.keyDeviceId, value: envelope.deviceId)
        let original = try Apply.applyEnvelope(db, registry: registry, envelope: envelope)
        if case .deferred = original { XCTFail("Canonical task deferred unexpectedly") }
        var wrapped = envelope
        wrapped.deviceId = "different-full-resync-transport"
        _ = try Apply.applyEnvelope(db, registry: registry, envelope: wrapped)
        // A rotated id must be read even within the same write transaction.
        try SyncCheckpoints.set(db, key: SyncCheckpoints.keyDeviceId, value: "rotated-identity")
        _ = try Apply.applyEnvelope(db, registry: registry, envelope: wrapped)
        XCTAssertThrowsError(try StoreTransactions.withSavepoint(db, "identity_probe") { db in
          try SyncCheckpoints.set(db, key: SyncCheckpoints.keyDeviceId, value: envelope.deviceId)
          _ = try Apply.applyEnvelope(db, registry: registry, envelope: wrapped)
          throw Probe.rollback
        })
        _ = try Apply.applyEnvelope(db, registry: registry, envelope: wrapped)
        XCTAssertEqual(try String.fetchOne(db, sql: "SELECT value FROM sync_checkpoints WHERE key = 'device_id'"),
          "rotated-identity")
        XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM error_logs WHERE source = 'sync.apply.device_collision'"), 0)
        XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM tasks WHERE id = ?", arguments: [first]), 1)
      }
    }
  }
}
