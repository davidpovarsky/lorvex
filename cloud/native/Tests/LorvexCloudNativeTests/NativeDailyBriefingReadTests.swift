import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexCloudNativeCore
import XCTest

/// Tests the additive reader using the original Bootstrap/Apply/Repo boundary.
public final class NativeDailyBriefingReadTests: XCTestCase {
  private let day = "2026-12-04"
  private let stamp = "2026-12-04T12:00:00.000Z"
  private let version = "1796385600000_0001_0000000000000041"

  private func envelope(
    text: String = "Original briefing", schema: UInt32 = LorvexVersion.payloadSchemaVersion,
    operation: SyncOperation = .upsert, version suppliedVersion: String? = nil,
    extra: [String: Any] = [:]
  ) throws -> SyncEnvelope {
    let rawVersion = suppliedVersion ?? version
    var payload: [String: Any] = operation == .delete ? ["version": rawVersion] : [
      "date": day, "briefing": text, "timezone": "UTC", "version": rawVersion,
      "created_at": stamp, "updated_at": stamp,
    ]
    for (key, value) in extra { payload[key] = value }
    return SyncEnvelope(entityType: .dailyBriefing, entityId: day, operation: operation,
      version: try Hlc.parseCanonical(rawVersion), payloadSchemaVersion: schema,
      payload: String(decoding: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), as: UTF8.self),
      deviceId: "briefing-fixture-device")
  }

  private func request(
    _ envelopes: [SyncEnvelope], id: String = "2026-12-04",
    action: String = "read_daily_briefing", contract: String? = "daily_briefing_read_v1",
    device: String = "lorvex-cloud-server", now: String? = nil, timezone: String? = nil,
    scope: String? = nil, observed: [String]? = nil, otherDate: String? = nil,
    dependency: String? = nil
  ) -> NativeRequest {
    NativeRequest(envelopes: envelopes, action: action,
      arguments: .init(id: id, dependsOnId: dependency, date: otherDate),
      deviceId: device, now: now, timezone: timezone, snapshotScope: scope,
      observedVersions: observed, commandContract: contract)
  }

  private func checkpointRows(_ store: LorvexStore) throws -> [String] {
    try store.writer.read { db in
      try String.fetchAll(db, sql: "SELECT key || '=' || value FROM sync_checkpoints ORDER BY key")
    }
  }

  private func outboxCount(_ store: LorvexStore) throws -> Int {
    try store.writer.read { db in
      try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox")!
    }
  }

  public func testOriginalScrubThenFoundationTrimPreservesVisibleMultilingualContent() throws {
    let original = try envelope(text: " \tשלום العربية 東京 😀 e\u{0301}\nSecond line\r\n ")
    let result = try NativeDailyBriefingRead.execute(request([original]))
    XCTAssertEqual(result.commandContract, "daily_briefing_read_v1")
    XCTAssertEqual(result.result.date, day)
    XCTAssertEqual(result.result.status, .materialized)
    XCTAssertEqual(result.result.briefing, "שלום العربية 東京 😀 é\nSecond line")
    XCTAssertNil(result.result.reason)
    XCTAssertEqual(original, try envelope(text: " \tשלום العربية 東京 😀 e\u{0301}\nSecond line\r\n "))
  }

  public func testZeroEnvelopeReadHasExplicitAbsentResult() throws {
    let result = try NativeDailyBriefingRead.execute(request([]))
    XCTAssertEqual(result.result.status, .absent)
    XCTAssertEqual(result.result.date, day)
    XCTAssertNil(result.result.briefing)
    XCTAssertNil(result.result.reason)
  }

  public func testOriginalDeleteCanCreateOnlyEphemeralTombstoneWithoutAuthoringClockOrOutbox() throws {
    let store = try Bootstrap.store()
    let beforeCheckpoints = try checkpointRows(store)
    let beforeOutbox = try outboxCount(store)
    let deletion = try envelope(operation: .delete)
    let result = try NativeDailyBriefingRead.materialize(deletion, in: store)
    XCTAssertEqual(result.result.status, .absent)
    XCTAssertNil(result.result.briefing)
    let requestedDay = day
    try store.writer.read { db in
      XCTAssertNil(try DailyBriefingRepo.briefing(db, date: requestedDay))
      let tombstone = try Tombstone.getTombstone(db,
        entityType: EntityName.dailyBriefing, entityId: requestedDay)
      XCTAssertEqual(tombstone?.version, deletion.version.description)
    }
    XCTAssertEqual(try checkpointRows(store), beforeCheckpoints)
    XCTAssertEqual(try outboxCount(store), beforeOutbox)
  }

  public func testOriginalForwardCompatibleSchemaUsesKnownBriefingFields() throws {
    let store = try Bootstrap.store()
    let checkpoints = try checkpointRows(store)
    let incoming = try envelope(text: "Forward text", schema: LorvexVersion.payloadSchemaVersion + 1, extra: ["future_note": "Opaque"])
    let result = try NativeDailyBriefingRead.materialize(incoming, in: store)
    XCTAssertEqual(result.result.status, .materialized)
    XCTAssertEqual(result.result.briefing, "Forward text")
    XCTAssertEqual(try outboxCount(store), 0)
    XCTAssertEqual(try checkpointRows(store), checkpoints)
  }

  public func testPayloadValidationPrecedesOriginalFutureSchemaDeferral() throws {
    let valid = try envelope(text: "Later text", schema: LorvexVersion.payloadSchemaVersion + 2)
    let deferred = try NativeDailyBriefingRead.execute(request([valid]))
    XCTAssertEqual(deferred.result.status, .deferred)
    XCTAssertEqual(deferred.result.reason, .schemaTooNew)
    XCTAssertNil(deferred.result.briefing)
    let invalid = try envelope(schema: LorvexVersion.payloadSchemaVersion + 2, extra: ["briefing": 42])
    let refused = try NativeDailyBriefingRead.execute(request([invalid]))
    XCTAssertEqual(refused.result.status, .refused)
    XCTAssertEqual(refused.result.reason, .invalidPayload)
  }

  public func testOriginalOperationalClockHoldHasTypedDeferredResult() throws {
    let held = try Hlc(physicalMs: Hlc.maxOperationalWirePhysicalMs,
      counter: Hlc.maxCounter, deviceSuffix: "0000000000000041")
    let incoming = try envelope(version: held.description)
    let result = try NativeDailyBriefingRead.execute(request([incoming]))
    XCTAssertEqual(result.result.status, .deferred)
    XCTAssertEqual(result.result.reason, .operationallyUnusableHlc)
    XCTAssertNil(result.result.briefing)
  }

  public func testOriginalBlankRefusalRollsBackMaterializationAndKeepsMetadata() throws {
    for text in ["", " \t\n\r "] {
      let store = try Bootstrap.store()
      let checkpoints = try checkpointRows(store)
      let incoming = try envelope(text: text)
      let result = try NativeDailyBriefingRead.materialize(incoming, in: store)
      XCTAssertEqual(result.result.status, .refused)
      XCTAssertEqual(result.result.reason, .invalidPayload)
      let requestedDay = day
      XCTAssertNil(try store.writer.read { db in
        try DailyBriefingRepo.briefing(db, date: requestedDay)
      })
      XCTAssertEqual(try outboxCount(store), 0)
      XCTAssertEqual(try checkpointRows(store), checkpoints)
    }
  }

  public func testOriginalEnvelopeBoundsProduceOnlyTypedRefusal() throws {
    var incoming = try envelope()
    incoming.deviceId = String(repeating: "d", count: SyncEnvelope.maxEnvelopeDeviceIdLen + 1)
    let result = try NativeDailyBriefingRead.execute(request([incoming]))
    XCTAssertEqual(result.result.status, .refused)
    XCTAssertEqual(result.result.reason, .invalidEnvelope)
    XCTAssertNil(result.result.briefing)
  }

  public func testContractDayKindCountAndUnrelatedContextFencesFailClosed() throws {
    let valid = try envelope()
    var wrongKind = valid
    wrongKind.entityType = .task
    var wrongDay = valid
    wrongDay.entityId = "2026-12-05"
    let requests = [
      request([valid], action: "complete_task"),
      request([valid], contract: nil),
      request([valid], contract: "other_contract"),
      request([valid], id: "2026-12-05"),
      request([valid], id: "2026-02-31"),
      request([wrongKind]), request([wrongDay]), request([valid, valid]),
      request([valid], device: ""), request([valid], now: stamp),
      request([valid], timezone: "UTC"), request([valid], scope: "independent_tasks_v2"),
      request([valid], observed: [version]), request([valid], otherDate: day),
      request([valid], dependency: "not-a-read-dependency"),
    ]
    for input in requests {
      XCTAssertThrowsError(try NativeDailyBriefingRead.execute(input)) { error in
        XCTAssertTrue(error is NativeError, "Contract failures are not compatibility absence")
      }
    }
  }

  public func testOriginalDatabaseFailurePropagatesInsteadOfBecomingAbsentOrRefused() throws {
    let store = try Bootstrap.store()
    let incoming = try envelope()
    try store.writer.write { db in
      try db.execute(sql: """
        CREATE TRIGGER briefing_fixture_abort BEFORE INSERT ON daily_briefings
        BEGIN SELECT RAISE(ABORT, 'briefing fixture database failure'); END;
        """)
    }
    let checkpoints = try checkpointRows(store)
    XCTAssertThrowsError(try NativeDailyBriefingRead.materialize(incoming, in: store)) { error in
      guard let applyError = error as? ApplyError else {
        XCTFail("Expected the original typed database error, got \(type(of: error))")
        return
      }
      if case .invalidPayload = applyError { XCTFail("A database error must not select compatibility null") }
    }
    let requestedDay = day
    XCTAssertNil(try store.writer.read { db in
      try DailyBriefingRepo.briefing(db, date: requestedDay)
    })
    XCTAssertEqual(try outboxCount(store), 0)
    XCTAssertEqual(try checkpointRows(store), checkpoints)
  }

  public func testResponseWireHasExactAcknowledgmentAndCannotExportMutationFields() throws {
    for envelopes in [[], [try envelope()]] {
      let response = try NativeDailyBriefingRead.execute(request(envelopes))
      let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(response)) as? [String: Any])
      XCTAssertEqual(Set(object.keys), Set(["command_contract", "result"]))
      XCTAssertEqual(object["command_contract"] as? String, "daily_briefing_read_v1")
      let result = try XCTUnwrap(object["result"] as? [String: Any])
      XCTAssertEqual(Set(result.keys), Set(["date", "status", "briefing", "reason"]))
      XCTAssertTrue(result["reason"] is NSNull)
      if envelopes.isEmpty { XCTAssertTrue(result["briefing"] is NSNull) }
    }
  }

  public func testFreshInvocationsDoNotInventPriorHistoryBehindFutureOrAbsentRows() throws {
    XCTAssertEqual(try NativeDailyBriefingRead.execute(request([envelope(text: "First")])).result.briefing, "First")
    XCTAssertEqual(try NativeDailyBriefingRead.execute(request([envelope(schema: LorvexVersion.payloadSchemaVersion + 2)])).result.status, .deferred)
    XCTAssertNil(try NativeDailyBriefingRead.execute(request([])).result.briefing)
    XCTAssertEqual(try NativeDailyBriefingRead.execute(request([envelope(text: "Second")])).result.briefing, "Second")
  }

  public func testUnexpectedExistingUpsertSkipIsAnErrorRatherThanAFalseEmptyRead() throws {
    let store = try Bootstrap.store()
    let newer = try envelope(text: "Existing", version: "1796385600000_0002_0000000000000041")
    XCTAssertEqual(try NativeDailyBriefingRead.materialize(newer, in: store).result.briefing, "Existing")
    let older = try envelope(text: "Older")
    XCTAssertThrowsError(try NativeDailyBriefingRead.materialize(older, in: store)) { error in
      XCTAssertTrue(error is NativeError)
    }
    let requestedDay = day
    XCTAssertEqual(try store.writer.read { db in
      try DailyBriefingRepo.briefing(db, date: requestedDay)
    }, "Existing")
    XCTAssertEqual(try outboxCount(store), 0)
  }
}
