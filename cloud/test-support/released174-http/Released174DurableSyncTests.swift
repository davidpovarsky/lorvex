import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexWorkflow
import LorvexCloudNativeCore
import XCTest

/// Test adapter only: the frozen released174 storage, Apply, TaskUpdate, HLC and
/// Outbox APIs perform every read/write. Three process invocations exercise restart.
public final class Released174DurableSyncTests: XCTestCase {
  private struct Page: Codable {
    let envelopes: [SyncEnvelope]
    let cursor: Int64?
  }
  private struct Pending: Codable, Equatable {
    let envelopes: [SyncEnvelope]
    let outboxIDs: [Int64]
  }
  private struct Receipt: Decodable {
    struct Result: Decodable { let status: String }
    let results: [Result]
  }
  private struct Migration: Decodable { let name: String }
  private let registry = EntityApplierRegistry(
    appliers: EntityApplierRegistry.defaultEntityAppliers())
  private let editedTitle = "עריכת Build174 לאחר קבלת העדכון"

  private func path(_ key: String) throws -> URL {
    URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment[key], key))
  }
  private func page(_ key: String) throws -> Page {
    try JSONDecoder().decode(Page.self, from: Data(contentsOf: path(key)))
  }
  private func pending(_ store: LorvexStore) throws -> Pending {
    // The original outbox rearms due retries while reading its pending page.
    try store.writer.write { db in
      let entries = try Outbox.getPending(db)
      return Pending(envelopes: entries.map(\.envelope), outboxIDs: entries.map(\.id))
    }
  }
  private func save(_ value: Pending, _ key: String) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
    try encoder.encode(value).write(to: path(key))
  }
  private func originalPending() throws -> Pending {
    try JSONDecoder().decode(Pending.self,
      from: Data(contentsOf: path("LORVEX_LEGACY_OUTBOX")))
  }
  private func open() throws -> LorvexStore {
    XCTAssertEqual(LorvexVersion.payloadSchemaVersion, 5)
    let source = try path("LORVEX_LEGACY_SOURCE").appendingPathComponent("schema")
    let directory = source.appendingPathComponent("migrations")
    let lock = try JSONDecoder().decode([String: Migration].self,
      from: Data(contentsOf: directory.appendingPathComponent("checksums.lock")))
    let migrations = try lock.compactMap { key, entry -> LorvexStore.SchemaMigration? in
      guard let version = Int(key), version >= 2 else { return nil }
      let suffix = try XCTUnwrap(entry.name.firstIndex(of: "_"))
      return try LorvexStore.SchemaMigration(version: version,
        name: String(entry.name[entry.name.index(after: suffix)...].dropLast(4)),
        sql: String(contentsOf: directory.appendingPathComponent(entry.name), encoding: .utf8))
    }.sorted { $0.version < $1.version }
    let store = try LorvexStore.open(at: path("LORVEX_LEGACY_DATABASE"),
      schemaSQL: String(contentsOf: source.appendingPathComponent("schema.sql"), encoding: .utf8),
      migrations: migrations, managed: true)
    XCTAssertNil(store.recovery, "A normal original-client restart must not reset data")
    return store
  }
  private func assertVisible(_ store: LorvexStore, _ envelope: SyncEnvelope,
    title: String? = nil) throws {
    let payload = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(envelope.payload.utf8)) as? [String: Any])
    try store.writer.read { db in
      for key in ["status", "rich_content"] {
        XCTAssertEqual(try String.fetchOne(db,
          sql: "SELECT \(key) FROM tasks WHERE id = ?", arguments: [envelope.entityId]),
          payload[key] as? String)
      }
      if let title {
        XCTAssertEqual(try String.fetchOne(db, sql: "SELECT title FROM tasks WHERE id = ?",
          arguments: [envelope.entityId]), title)
      }
    }
  }

  public func testProjectedReadEditAndDurableOutbox() throws {
    XCTAssertFalse(FileManager.default.fileExists(atPath: try path("LORVEX_LEGACY_DATABASE").path),
      "Each acceptance run requires a fresh disposable database")
    let initial = try XCTUnwrap(page("LORVEX_LEGACY_INITIAL_PAGE").envelopes.first {
      $0.entityType == .task
    })
    let updatePage = try page("LORVEX_LEGACY_UPDATED_PAGE")
    let updated = try XCTUnwrap(updatePage.envelopes.last {
      $0.entityType == .task && $0.entityId == initial.entityId
    })
    XCTAssertEqual(updated.payloadSchemaVersion, 5)
    let store = try open()
    defer { try? store.writer.close() }
    try store.writer.write { db in
      XCTAssertEqual(try Apply.applyEnvelope(db, registry: registry, envelope: initial), .applied)
      XCTAssertEqual(try Apply.applyEnvelope(db, registry: registry, envelope: updated), .applied)
      try SyncCheckpoints.set(db, key: "oracle_cloud.cursor",
        value: String(try XCTUnwrap(updatePage.cursor)))
    }
    try assertVisible(store, updated)
    let device = try store.writer.write { db in try SyncCheckpoints.getOrCreateDeviceId(db) }
    let session = HlcSession(handle: try NativeClock(deviceId: device,
      date: Date(timeIntervalSince1970: Double(updated.version.physicalMs + 1000) / 1000)))
    try store.writer.write { db in
      let status = try XCTUnwrap(String.fetchOne(db, sql: "SELECT status FROM tasks WHERE id = ?",
        arguments: [initial.entityId]))
      var effects = TaskUpdateSyncEffects()
      var changedDependencies: [String] = []
      try TaskUpdate.applySingleUpdateInSavepoint(db, hlc: session,
        update: TaskUpdateInput(id: initial.entityId, title: .set(editedTitle)),
        beforeStatus: status, now: SyncTimestampFormat.syncTimestampNow(),
        syncEffects: &effects, depChangedIds: &changedDependencies)
      XCTAssertEqual(effects.taskUpsertIds, [initial.entityId])
      XCTAssertTrue(changedDependencies.isEmpty)
      let payload = try OutboxEnqueue.readEntityPayloadSnapshot(db,
        entityType: EntityKind.task.asString, entityId: initial.entityId)
      try OutboxEnqueue.enqueuePayloadUpsert(db, entityType: EntityKind.task.asString,
        entityId: initial.entityId, payload: payload,
        context: .init(version: session.nextVersionString(), deviceId: device,
          registerIntent: .inferredLocalMutation(entityType: .task, from: payload)))
    }
    let queued = try pending(store)
    XCTAssertEqual(queued.envelopes.count, 1)
    XCTAssertEqual(queued.envelopes[0].payloadSchemaVersion, 5)
    XCTAssertGreaterThan(queued.envelopes[0].version, updated.version)
    try assertVisible(store, updated, title: editedTitle)
    try save(queued, "LORVEX_LEGACY_OUTBOX")
    try store.writer.close()
    let reopened = try open()
    defer { try? reopened.writer.close() }
    XCTAssertEqual(try pending(reopened), queued)
    try assertVisible(reopened, updated, title: editedTitle)
    XCTAssertEqual(try reopened.writer.read {
      try SyncCheckpoints.get($0, key: "oracle_cloud.cursor")
    }, String(try XCTUnwrap(updatePage.cursor)))
  }

  public func testPendingOutboxSurvivesProcessRestart() throws {
    let store = try open()
    defer { try? store.writer.close() }
    let saved = try originalPending()
    XCTAssertFalse(saved.envelopes.isEmpty)
    let recovered = try pending(store)
    XCTAssertEqual(recovered, saved, "Restart must retain exact outbox IDs, schema, HLC and payload bytes")
    try save(recovered, "LORVEX_LEGACY_REPLAY_OUTBOX")
  }

  public func testConfirmedReceiptAndNextUpdateSurviveAnotherRestart() throws {
    let saved = try originalPending()
    let receipt = try JSONDecoder().decode(Receipt.self,
      from: Data(contentsOf: path("LORVEX_LEGACY_CONFIRMED_RECEIPT")))
    XCTAssertEqual(receipt.results.count, saved.envelopes.count)
    XCTAssertTrue(receipt.results.allSatisfy { ["accepted", "duplicate"].contains($0.status) })
    let updatePage = try page("LORVEX_LEGACY_UPDATED_PAGE")
    let updated = try XCTUnwrap(updatePage.envelopes.last {
      $0.entityType == .task && $0.entityId == saved.envelopes[0].entityId
    })
    XCTAssertEqual(updated.payloadSchemaVersion, 5)
    XCTAssertGreaterThan(updated.version, saved.envelopes[0].version)
    let store = try open()
    defer { try? store.writer.close() }
    XCTAssertEqual(try pending(store), saved)
    try store.writer.write { db in
      try Outbox.markManySynced(db, outboxIds: saved.outboxIDs,
        syncedAt: SyncTimestampFormat.syncTimestampNow())
      XCTAssertEqual(try Apply.applyEnvelope(db, registry: registry, envelope: updated), .applied)
      try SyncCheckpoints.set(db, key: "oracle_cloud.cursor",
        value: String(try XCTUnwrap(updatePage.cursor)))
    }
    XCTAssertTrue(try pending(store).envelopes.isEmpty)
    try assertVisible(store, updated, title: editedTitle)
    try store.writer.close()
    let reopened = try open()
    defer { try? reopened.writer.close() }
    XCTAssertTrue(try pending(reopened).envelopes.isEmpty)
    try assertVisible(reopened, updated, title: editedTitle)
  }
}
