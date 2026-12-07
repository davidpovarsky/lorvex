import Foundation
import GRDB
import CryptoKit
import LorvexDomain
import LorvexStore
import LorvexSync
import XCTest

final class PopulatedMigrationUpgradeTests: XCTestCase {
  private struct MigrationEntry: Decodable { let name: String; let sha256: String }
  private struct TableState: Equatable {
    let columns: [String]
    let rows: [[String]]
  }
  // Published Build 174 / 3d87d0a5. These are the original normalized SQL
  // checksums, not the SHA-256 of raw SQL file bytes.
  private let releasedChecksums = [
    "001": "371702cd84d4054b7156448bc221550a95f1386939627cacf5584f9cefeb8f67",
    "002": "d730e60c6da3837ee69015652eaa8ad8d76a0f84ada6274f98965ec1d5489b77",
    "003": "76d49e9d3d8871f7dc40cad8ea2ff754639761181754e83a6e3477f39b261e00",
    "004": "2bfd3e51c02be5d3d21f5ced58cc474c8bb41afa830a80c9ab324c13a059290e",
    "005": "d6f9c5f7b6cc24baac067f65cb9446700a5e77f1ba2542ef20241f7d9c5e876a",
    "006": "323c7613fd0a075e2a8d7757d5fe9b2a32fec9f2a3dfbdb513e22df8e339c7bc",
    "007": "68d071ff57b5cd06fb5fd9798015664d9c10789136ba743bdd4c489b9affbf8f",
    "008": "54d428e1ddad715754178bc8d665da0e7d5f72e8a906f55e02383a0c8b2bd53d",
  ]
  private func quote(_ name: String) -> String {
    "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }
  private func hash(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
  private func snapshot(_ store: LorvexStore, columns: [String: [String]]? = nil) throws -> [String: TableState] {
    try store.writer.read { db in
      XCTAssertEqual(try String.fetchOne(db, sql: "PRAGMA integrity_check"), "ok")
      XCTAssertTrue(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
      let names = try columns?.keys.sorted() ?? String.fetchAll(db,
        sql: "SELECT name FROM sqlite_master WHERE type='table' AND name!='schema_migrations' ORDER BY name")
      var result: [String: TableState] = [:]
      for name in names {
        let fields = try columns?[name] ?? Row.fetchAll(db, sql: "PRAGMA table_info(\(quote(name)))")
          .map { $0["name"] as String }
        let selections = fields.map { "quote(\(quote($0)))" }.joined(separator: ",")
        let records = try Row.fetchAll(db, sql: "SELECT \(selections) FROM \(quote(name))")
        let values = records.map { row in fields.indices.map { row[$0] as String } }
          .sorted { $0.lexicographicallyPrecedes($1) }
        result[name] = TableState(columns: fields, rows: values)
      }
      return result
    }
  }
  private func recordedMigrations(_ store: LorvexStore, through version: Int = 10) throws -> [[String]] {
    try store.writer.read { db in
      try Row.fetchAll(db, sql: "SELECT version,name,checksum FROM schema_migrations WHERE version<=? ORDER BY version",
        arguments: [version]).map { row in
          [String(row["version"] as Int), row["name"] as String, row["checksum"] as String]
        }
    }
  }

  func testPopulatedVersionEightUpgradeAndBothBackupRestoresPreserveAllRows() throws {
    let fm = FileManager.default
    var repo = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { repo.deleteLastPathComponent() }
    let schema = try String(contentsOf: repo.appendingPathComponent("schema/schema.sql"), encoding: .utf8)
    let directory = repo.appendingPathComponent("schema/migrations")
    let entries = try JSONDecoder().decode([String: MigrationEntry].self,
      from: Data(contentsOf: directory.appendingPathComponent("checksums.lock")))
    for (version, expected) in releasedChecksums {
      XCTAssertEqual(entries[version]?.sha256, expected, "Released checksum \(version) remains frozen")
    }
    XCTAssertEqual(MigrationSqlChecksum.hexDigest(schema), releasedChecksums["001"])
    XCTAssertEqual(hash(try Data(contentsOf: repo.appendingPathComponent("schema/sync_payload/005.json"))),
      "b30e52f0fa6ec19ac15d0ab285f8b55bf3ea451707a3f0e43e22d5a75cda339b", "Released payload v5 is unchanged")
    let migrations = try entries.compactMap { key, entry -> LorvexStore.SchemaMigration? in
      guard let version = Int(key), version >= 2 else { return nil }
      let sql = try String(contentsOf: directory.appendingPathComponent(entry.name), encoding: .utf8)
      XCTAssertEqual(MigrationSqlChecksum.hexDigest(sql), entry.sha256)
      let name = String(entry.name.dropFirst(4).dropLast(4))
      return LorvexStore.SchemaMigration(version: version, name: name, sql: sql)
    }.sorted { $0.version < $1.version }
    XCTAssertEqual(migrations.map(\.version), Array(2...10))

    let fixtureData = try Data(contentsOf: repo.appendingPathComponent("cloud/native/test-fixtures/released-v5-native-envelope.json"))
    let envelope = try JSONDecoder().decode(SyncEnvelope.self, from: fixtureData)
    XCTAssertEqual(envelope.payloadSchemaVersion, 5)
    try envelope.validate().get()
    XCTAssertTrue(try SyncPayloadTransportValidation.violations(for: envelope).isEmpty)
    let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(envelope.payload.utf8)) as? [String: Any])
    let id = envelope.entityId, version = envelope.version.description
    let rich = try XCTUnwrap(payload["rich_content"] as? String)
    let now = try XCTUnwrap(payload["updated_at"] as? String)
    let workspace = fm.temporaryDirectory.appendingPathComponent("lorvex-v8-upgrade-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: workspace) }
    let database = workspace.appendingPathComponent("source.sqlite")
    let backupV8 = workspace.appendingPathComponent("backup-v8.sqlite")
    let backupV10 = workspace.appendingPathComponent("backup-v10.sqlite")
    let checksum = MigrationSqlChecksum.hexDigest(schema)
    let old = try LorvexStore.open(at: database, schemaSQL: schema, schemaChecksum: checksum,
      migrations: migrations.filter { $0.version <= 8 })
    defer { try? old.writer.close() }
    XCTAssertNil(old.recovery)
    try old.writer.write { db in
      // Direct SQL models already persisted released-v8 rows. No current-domain
      // creation API is asked to write to a schema that predates its columns.
      try db.execute(sql: """
        INSERT INTO tasks
          (id,title,body,status,priority,list_id,version,created_at,updated_at,rich_content,
           content_version,schedule_version,lifecycle_version,archive_version)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """, arguments: [id, payload["title"] as? String, payload["body"] as? String,
          payload["status"] as? String, payload["priority"] as? Int, payload["list_id"] as? String,
          version, payload["created_at"] as? String, now, rich, payload["content_version"] as? String,
          payload["schedule_version"] as? String, payload["lifecycle_version"] as? String,
          payload["archive_version"] as? String])
      try db.execute(sql: """
        INSERT INTO task_reminders (id,task_id,reminder_at,version,created_at,rich_content)
        VALUES ('migration-reminder',?,?,?,?,?)
        """, arguments: [id, now, version, now, rich])
      try db.execute(sql: """
        INSERT INTO sync_outbox
          (entity_type,entity_id,operation,version,payload_schema_version,payload,device_id)
        VALUES ('task',?,'upsert',?,5,?,'original-v5-offline')
        """, arguments: [id, version, envelope.payload])
      try db.execute(sql: "INSERT INTO sync_checkpoints(key,value) VALUES('migration-fixture-cursor','owned-v8-cursor-42')")
    }
    let before = try snapshot(old)
    XCTAssertEqual(before["tasks"]?.rows.count, 1)
    XCTAssertEqual(before["task_reminders"]?.rows.count, 1)
    XCTAssertEqual(before["sync_outbox"]?.rows.count, 1)
    let recordedV8 = try recordedMigrations(old, through: 8)
    XCTAssertEqual(recordedV8.count, 8)
    let oldBackupWriter = try DatabaseQueue(path: backupV8.path)
    try old.writer.backup(to: oldBackupWriter)
    try oldBackupWriter.close()
    try old.writer.close()

    let upgraded = try LorvexStore.open(at: database, schemaSQL: schema, schemaChecksum: checksum,
      migrations: migrations, managed: true)
    defer { try? upgraded.writer.close() }
    XCTAssertNil(upgraded.recovery, "A valid populated database must not be quarantined or reset")
    XCTAssertEqual(try snapshot(upgraded, columns: before.mapValues(\.columns)), before)
    XCTAssertEqual(try recordedMigrations(upgraded, through: 8), recordedV8)
    XCTAssertEqual(try recordedMigrations(upgraded).map { $0[0] }, (1...10).map(String.init))
    try upgraded.writer.read { db in
      XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM local_task_restore_progress"), 0)
      XCTAssertNil(try String.fetchOne(db, sql: "SELECT recurrence_release_versions FROM tasks WHERE id=?", arguments: [id]))
    }
    let upgradeState = try snapshot(upgraded)
    let restoredV8 = workspace.appendingPathComponent("restored-v8.sqlite")
    try fm.copyItem(at: backupV8, to: restoredV8)
    let restoredUpgrade = try LorvexStore.open(at: restoredV8, schemaSQL: schema, schemaChecksum: checksum,
      migrations: migrations, managed: true)
    defer { try? restoredUpgrade.writer.close() }
    XCTAssertNil(restoredUpgrade.recovery)
    XCTAssertEqual(try snapshot(restoredUpgrade), upgradeState, "The original backup upgrades to exactly the same rows")
    XCTAssertEqual(try recordedMigrations(restoredUpgrade), try recordedMigrations(upgraded))
    try restoredUpgrade.writer.close()

    let releases = "[{\"authorized_through\":\"\(version)\",\"successor_id\":\"019ad4b2-0000-7000-8000-000000000112\"}]"
    try upgraded.writer.write { db in
      try db.execute(sql: "UPDATE tasks SET recurrence_release_versions=? WHERE id=?", arguments: [releases, id])
      try db.execute(sql: """
        INSERT INTO local_task_restore_progress(task_id,record_digest,task_row_version,remaining_steps)
        VALUES (?,?,?,3)
        """, arguments: [id, Data(repeating: 7, count: 32), version])
    }
    let current = try snapshot(upgraded)
    let recordedV10 = try recordedMigrations(upgraded)
    XCTAssertEqual(current["local_task_restore_progress"]?.rows.count, 1)
    let newBackupWriter = try DatabaseQueue(path: backupV10.path)
    try upgraded.writer.backup(to: newBackupWriter)
    try newBackupWriter.close()
    try upgraded.writer.close()

    let reopened = try LorvexStore.open(at: database, schemaSQL: schema, schemaChecksum: checksum,
      migrations: migrations, managed: true)
    defer { try? reopened.writer.close() }
    XCTAssertNil(reopened.recovery)
    XCTAssertEqual(try snapshot(reopened), current, "Reopen must not replay migrations or alter data")
    XCTAssertEqual(try recordedMigrations(reopened), recordedV10)
    try reopened.writer.close()
    let restoredV10 = workspace.appendingPathComponent("restored-v10.sqlite")
    try fm.copyItem(at: backupV10, to: restoredV10)
    let restoredCurrent = try LorvexStore.open(at: restoredV10, schemaSQL: schema, schemaChecksum: checksum,
      migrations: migrations, managed: true)
    defer { try? restoredCurrent.writer.close() }
    XCTAssertNil(restoredCurrent.recovery)
    XCTAssertEqual(try snapshot(restoredCurrent), current, "Both new recurrence history and local restore progress survive backup")
    XCTAssertEqual(try recordedMigrations(restoredCurrent), recordedV10)
    try restoredCurrent.writer.close()

    let summary: [String: Any] = [
      "fromVersion": 8, "toVersion": 10, "releasedChecksumsUnchanged": true,
      "allOriginalTableRowsPreserved": true, "bothBackupRestoresEqual": true,
      "reopenIdempotent": true, "oldTables": before.count, "currentTables": current.count,
      "rowCounts": current.mapValues { $0.rows.count }, "migrationRows": recordedV10,
      "legacyEnvelopeSHA256": hash(fixtureData),
      "backupV8SHA256": hash(try Data(contentsOf: backupV8)),
      "backupV10SHA256": hash(try Data(contentsOf: backupV10)),
    ]
    let receipt = try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
    if let target = ProcessInfo.processInfo.environment["LORVEX_MIGRATION_EVIDENCE"] {
      let output = URL(fileURLWithPath: target, isDirectory: true)
      try fm.createDirectory(at: output, withIntermediateDirectories: true)
      for artifact in [backupV8, backupV10] {
        try fm.copyItem(at: artifact, to: output.appendingPathComponent(artifact.lastPathComponent))
      }
      try receipt.write(to: output.appendingPathComponent("migration-restore.json"), options: .withoutOverwriting)
    }
    print("POPULATED_MIGRATION_ACCEPTANCE " + String(decoding: receipt, as: UTF8.self))
  }
}
