import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexWorkflow
import Synchronization
import XCTest
import LorvexCloudNativeCore

public final class PayloadValidationSessionTests: XCTestCase {
  private let id = "019ad4b2-0000-7000-8000-000000000011"
  private let otherId = "019ad4b2-0000-7000-8000-000000000012"
  private let now = "2026-11-27T00:00:00.000Z"

  private func fixture() throws -> SyncEnvelope {
    let store = try Bootstrap.store()
    let clock = HlcSession(handle: try NativeClock(deviceId: "validation-fixture",
      date: Date(timeIntervalSince1970: 1_795_000_000)))
    return try store.writer.write { db in
      try SyncCheckpoints.set(db, key: SyncCheckpoints.keyDeviceId, value: "validation-fixture")
      try PreferenceRepo.setPreference(db, key: PreferenceKeys.prefTimezone,
        value: "\"UTC\"", version: clock.nextVersionString(), now: now)
      _ = try TaskCreate.createTask(db, hlc: clock,
        input: CreateTaskInput(id: id, task: .init(title: "Validation fixture")))
      _ = try Outbox.enqueueAllLiveForFullResync(db)
      return try XCTUnwrap(Outbox.getPending(db).first { $0.envelope.entityType == .task }?.envelope)
    }
  }

  private func modified(_ row: SyncEnvelope, _ fields: [String: Any]) throws -> SyncEnvelope {
    var row = row
    var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(row.payload.utf8)) as? [String: Any])
    for (key, value) in fields { payload[key] = value }
    row.payload = String(decoding: try JSONSerialization.data(withJSONObject: payload,
      options: [.sortedKeys]), as: UTF8.self)
    return row
  }

  public func testExactEnvelopeKeysPreserveUncachedValidationAcrossFieldChanges() throws {
    let good = try fixture()
    var rows = [good]
    var changed = good; changed.entityType = .tag; rows.append(changed)
    changed = good; changed.entityId = otherId; rows.append(changed)
    changed = good; changed.operation = .delete; rows.append(changed)
    changed = good
    changed.version = try Hlc(physicalMs: good.version.physicalMs + 1, counter: 0,
      deviceSuffix: good.version.deviceSuffix)
    rows.append(changed)
    changed = good; changed.payloadSchemaVersion = 0; rows.append(changed)
    rows.append(try modified(good, ["title": 42]))
    changed = good; changed.deviceId = "another-device"; rows.append(changed)
    let expected = try rows.map { Data(try SyncPayloadTransportValidation.violations(for: $0).joined(separator: "\n").utf8) }
    XCTAssertTrue(expected[0].isEmpty)
    XCTAssertFalse(expected[5].isEmpty)
    XCTAssertFalse(expected[6].isEmpty)
    let session = SyncPayloadTransportValidation.Session(maximumEntries: 32,
      maximumRetainedBytes: 1024 * 1024)
    defer { session.clear() }
    try session.withScope {
      for order in [Array(rows.indices), Array(rows.indices.reversed()), Array(rows.indices)] {
        for index in order {
          let actual = Data(try SyncPayloadTransportValidation.violations(for: rows[index]).joined(separator: "\n").utf8)
          XCTAssertEqual(actual, expected[index], "envelope variant \(index)")
        }
      }
    }
  }

  public func testCanonicallyEquivalentUnicodeUsesDifferentRawByteKeys() throws {
    let good = try fixture()
    var composed = good, decomposed = good
    composed.payload = String(good.payload.dropLast()) + ",\"caf\u{00e9}\":true}"
    decomposed.payload = String(good.payload.dropLast()) + ",\"cafe\u{0301}\":true}"
    XCTAssertEqual(composed.payload, decomposed.payload, "Swift String equality folds canonical equivalence")
    XCTAssertNotEqual(Data(composed.payload.utf8), Data(decomposed.payload.utf8))
    let expected = try [composed, decomposed].map {
      Data(try SyncPayloadTransportValidation.violations(for: $0).joined(separator: "\n").utf8)
    }
    XCTAssertNotEqual(expected[0], expected[1], "original diagnostic bytes retain the peer spelling")
    let session = SyncPayloadTransportValidation.Session(maximumEntries: 4, maximumRetainedBytes: 65536)
    defer { session.clear() }
    try session.withScope {
      for _ in 0..<2 {
        for (index, row) in [composed, decomposed].enumerated() {
          XCTAssertEqual(Data(try SyncPayloadTransportValidation.violations(for: row).joined(separator: "\n").utf8),
            expected[index])
        }
      }
    }
  }

  public func testExhaustedBudgetsFallBackToOriginalValidation() throws {
    let good = try fixture(), bad = try modified(good, ["title": 42])
    for (entries, bytes) in [(0, 0), (1, 1), (1, 1024 * 1024)] {
      let session = SyncPayloadTransportValidation.Session(maximumEntries: entries, maximumRetainedBytes: bytes)
      defer { session.clear() }
      try session.withScope {
        for row in [good, bad, good, bad] {
          let actual = try SyncPayloadTransportValidation.violations(for: row)
          XCTAssertEqual(actual.isEmpty, row.payload == good.payload)
        }
      }
    }
  }

  public func testWriterQueueRetainsOriginalApplyValidationAndRollback() throws {
    let good = try fixture(), bad = try modified(good, ["title": 42])
    let session = SyncPayloadTransportValidation.Session(maximumEntries: 4, maximumRetainedBytes: 65536)
    defer { session.clear() }
    try session.withScope {
      XCTAssertTrue(try SyncPayloadTransportValidation.violations(for: good).isEmpty)
      XCTAssertFalse(try SyncPayloadTransportValidation.violations(for: bad).isEmpty)
    }
    let store = try Bootstrap.store()
    let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())
    try store.writer.write { db in
      try session.withScope {
        _ = try Apply.applyEnvelope(db, registry: registry, envelope: good)
      }
    }
    XCTAssertThrowsError(try store.writer.write { db in
      try session.withScope {
        try db.execute(sql: "UPDATE tasks SET title = 'must roll back' WHERE id = ?", arguments: [id])
        _ = try Apply.applyEnvelope(db, registry: registry, envelope: bad)
      }
    })
    let title = try store.writer.read { db in
      try String.fetchOne(db, sql: "SELECT title FROM tasks WHERE id = ?", arguments: [id])
    }
    XCTAssertEqual(title, "Validation fixture")
  }

  public func testNestedThrowingScopesDoNotRetainSessions() throws {
    enum Probe: Error { case stopped }
    let good = try fixture()
    weak var outer: SyncPayloadTransportValidation.Session?
    weak var inner: SyncPayloadTransportValidation.Session?
    func run() throws {
      let first = SyncPayloadTransportValidation.Session(maximumEntries: 4, maximumRetainedBytes: 65536)
      outer = first
      try first.withScope {
        _ = try SyncPayloadTransportValidation.violations(for: good)
        let second = SyncPayloadTransportValidation.Session(maximumEntries: 4, maximumRetainedBytes: 65536)
        inner = second
        try second.withScope {
          _ = try SyncPayloadTransportValidation.violations(for: good)
          throw Probe.stopped
        }
      }
    }
    XCTAssertThrowsError(try run())
    XCTAssertNil(outer)
    XCTAssertNil(inner)
    XCTAssertTrue(try SyncPayloadTransportValidation.violations(for: good).isEmpty)
  }

  public func testConcurrentSessionsKeepValidationResultsIndependent() throws {
    let good = try fixture(), bad = try modified(good, ["title": 42])
    let failures = Mutex<[String]>([])
    DispatchQueue.concurrentPerform(iterations: 8) { index in
      let session = SyncPayloadTransportValidation.Session(maximumEntries: 2, maximumRetainedBytes: 65536)
      defer { session.clear() }
      do {
        try session.withScope {
          for _ in 0..<5 {
            if try !SyncPayloadTransportValidation.violations(for: good).isEmpty
              || SyncPayloadTransportValidation.violations(for: bad).isEmpty {
              failures.withLock { $0.append("session \(index) mixed valid/invalid results") }
            }
          }
        }
      } catch {
        failures.withLock { $0.append(String(describing: error)) }
      }
    }
    XCTAssertEqual(failures.withLock { $0 }, [])
  }

  public func testOriginalPreflightErrorClassMessageAndPrecedenceRemain() throws {
    let good = try fixture()
    var malformed = good; malformed.entityId = otherId; malformed.payload = "{}"
    var future = good; future.payloadSchemaVersion = LorvexVersion.payloadSchemaVersion + 1
    var badHeader = good; badHeader.deviceId = ""
    let unusable = try Hlc(physicalMs: Hlc.maxOperationalWirePhysicalMs, counter: Hlc.maxCounter,
      deviceSuffix: "abcdabcdabcdabcd")
    var held = try modified(good, [
      "version": unusable.description, "content_version": unusable.description,
      "schedule_version": unusable.description, "lifecycle_version": unusable.description,
      "archive_version": unusable.description,
    ])
    held.version = unusable
    let missingParent = try modified(good, ["list_id": "019ad4b2-0000-7000-8000-000000000099"])
    var localAudit = good; localAudit.entityType = .aiChangelog; localAudit.payload = "{}"
    var localOnly = good; localOnly.entityType = .deviceState; localOnly.payload = "{}"
    let cases = [[malformed, future], [malformed, malformed], [malformed, badHeader],
      [held, malformed], [missingParent, malformed], [localAudit, good]]
    XCTAssertThrowsError(try NativeExecutor.execute(.init(envelopes: [localOnly, good],
      action: "start_task", arguments: .init(id: id), now: now, timezone: "UTC"))) { error in
      XCTAssertEqual(error as? EnvelopeValidationError,
        .unsafeEntityId(entityId: self.id, reason: "syncable entity kind"))
    }
    for rows in cases {
      XCTAssertThrowsError(try NativeExecutor.execute(.init(envelopes: rows, action: "start_task",
        arguments: .init(id: id), now: now, timezone: "UTC"))) { error in
        guard case NativeError.incompleteSnapshot(let message) = error else {
          return XCTFail("Expected original preflight payload error, got \(error)")
        }
        XCTAssertEqual(message, "canonical payload validation failed")
      }
    }
  }
}
