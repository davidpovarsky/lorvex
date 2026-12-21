import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexWorkflow
import XCTest
import LorvexCloudNativeCore

/// Exercise the original Workflow -> Outbox -> Apply path, not a replacement
/// text validator. The native app services delegate to these same writers.
public final class NativeOptionalBodyInvariantTests: XCTestCase {
  private let target = "019ad4b2-0000-7000-8000-000000000011"
  private let created = "019ad4b2-0000-7000-8000-000000000012"
  private let now = "2026-12-04T07:20:00.000Z"
  private let rich = #"{"schemaVersion":1,"source":"Checklist","plainText":"תוכן","snapshot":{"values":{"checked":true,"answer":"תשובה","count":3}}}"#
  private let invalidBodies = [
    " \t\r\n ",
    "\u{00a0}\u{1680}\u{2000}\u{200a}\u{202f}\u{205f}\u{3000}",
    "\u{0000}\u{0085}\u{200b} \u{200c}\n\u{2028}\u{2029}\u{e007f}",
  ]

  private struct Fixture {
    let store: LorvexStore
    let hlc: HlcSession
  }

  private func fixture() throws -> Fixture {
    let store = try Bootstrap.store()
    let hlc = HlcSession(handle: try NativeClock(deviceId: "native-body-fixture",
      date: Date(timeIntervalSince1970: 1_796_368_800)))
    try store.writer.write { db in
      try SyncCheckpoints.set(db, key: SyncCheckpoints.keyDeviceId, value: "native-body-fixture")
      try PreferenceRepo.setPreference(db, key: PreferenceKeys.prefTimezone,
        value: "\"UTC\"", version: hlc.nextVersionString(), now: now)
      // Use the current database identity. Migration 002 deliberately removed
      // the retired transport's account/generation tables.
      _ = try SyncCheckpoints.getOrCreateDatabaseInstanceId(db,
        generate: { "019ad4b2-0000-7000-8000-000000000019" })
      _ = try TaskCreate.createTask(db, hlc: hlc,
        input: CreateTaskInput(id: target, task: .init(title: "Original task", body: .set("Original notes"))))
      try db.execute(sql: "UPDATE tasks SET rich_content = ? WHERE id = ?", arguments: [rich, target])
      let report = try Outbox.enqueueAllLiveForFullResync(db)
      XCTAssertEqual(report.skipped, 0)
    }
    return Fixture(store: store, hlc: hlc)
  }

  /// Include tasks, the actual outbox, persisted HLC versions/checkpoints,
  /// database identity, audit and every other current original table.
  private func snapshot(_ store: LorvexStore) throws -> [String: [String]] {
    try store.writer.read { db in
      let names = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")
      var result: [String: [String]] = [:]
      for name in names {
        let quoted = "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        result[name] = try Row.fetchAll(db, sql: "SELECT * FROM " + quoted).map { Data($0.description.utf8).base64EncodedString() }.sorted()
      }
      return result
    }
  }

  private func create(_ fixture: Fixture, body: Patch<String>) throws {
    try fixture.store.writer.write { db in
      _ = try TaskCreate.createTask(db, hlc: fixture.hlc,
        input: CreateTaskInput(id: created, task: .init(title: "Created task", body: body)))
      let report = try Outbox.enqueueAllLiveForFullResync(db)
      XCTAssertEqual(report.skipped, 0)
    }
  }

  private func update(_ fixture: Fixture, body: Patch<String>,
    title: Patch<String> = .unset, richContent: Patch<String> = .unset) throws {
    _ = try TaskUpdate.updateTask(fixture.store.writer, hlc: fixture.hlc,
      input: TaskUpdateInput(id: target, title: title, body: body, richContent: richContent))
    try fixture.store.writer.write { db in
      let report = try Outbox.enqueueAllLiveForFullResync(db)
      XCTAssertEqual(report.skipped, 0)
    }
  }

  private func localText(_ fixture: Fixture, id: String, column: String) throws -> String? {
    precondition(["body", "rich_content", "title"].contains(column))
    return try fixture.store.writer.read { db in
      try String.fetchOne(db, sql: "SELECT " + column + " FROM tasks WHERE id = ?", arguments: [id])
    }
  }

  private func assertTextBytes(_ actual: String?, _ expected: String?,
    file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(actual.map { Array($0.utf8) } == expected.map { Array($0.utf8) },
      "Original text bytes differ", file: file, line: line)
  }

  private func roundTrip(_ fixture: Fixture, id: String) throws -> [String: JSONValue] {
    // getPending re-arms eligible retries; its original contract needs a writer.
    let envelopes = try fixture.store.writer.write { db in
      try Outbox.getPending(db).map(\.envelope)
    }
    let response = try NativeExecutor.execute(.init(envelopes: envelopes, action: "start_task",
      arguments: .init(id: id), now: now, timezone: "UTC"))
    guard case .object(let task) = response.result.task else {
      throw NSError(domain: "NativeOptionalBodyInvariantTests", code: 1)
    }
    return task
  }

  public func testCreateRejectsUnapplyableWhitespaceWithoutAnyPersistedMutation() throws {
    for (index, body) in invalidBodies.enumerated() {
      let fixture = try fixture(), before = try snapshot(fixture.store)
      var writeError: Error?
      do { try create(fixture, body: .set(body)) } catch { writeError = error }
      XCTAssertEqual(writeError as? ValidationError, .empty("body"), "create case \(index)")
      XCTAssertTrue(try snapshot(fixture.store) == before, "Rejected create changed persisted data, outbox or metadata")
      var inboundError: Error?
      do { _ = try roundTrip(fixture, id: target) } catch { inboundError = error }
      print("NATIVE-BODY create \(index): writer=\(writeError == nil ? "accepted" : "rejected"); originalApply=\(inboundError == nil ? "accepted" : "rejected")")
      if let inboundError { print("NATIVE-BODY original inbound error: \(inboundError)") }
      XCTAssertNil(inboundError, "Existing account must remain applyable after rejected create")
    }
  }

  public func testUpdateRejectsUnapplyableWhitespaceBeforeChangingTitleRichStateOrMetadata() throws {
    for (index, body) in invalidBodies.enumerated() {
      let fixture = try fixture(), before = try snapshot(fixture.store)
      var writeError: Error?
      do {
        try update(fixture, body: .set(body), title: .set("Must not replace"), richContent: .clear)
      } catch { writeError = error }
      XCTAssertEqual(writeError as? ValidationError, .empty("body"), "update case \(index)")
      XCTAssertTrue(try snapshot(fixture.store) == before, "Rejected update changed task, outbox or database identity metadata")
      XCTAssertEqual(try localText(fixture, id: target, column: "body"), "Original notes")
      assertTextBytes(try localText(fixture, id: target, column: "rich_content"), rich)
      var inboundError: Error?
      do { _ = try roundTrip(fixture, id: target) } catch { inboundError = error }
      print("NATIVE-BODY update \(index): writer=\(writeError == nil ? "accepted" : "rejected"); originalApply=\(inboundError == nil ? "accepted" : "rejected")")
      if let inboundError { print("NATIVE-BODY original inbound error: \(inboundError)") }
      XCTAssertNil(inboundError, "Existing account must remain applyable after rejected update")
    }
  }

  public func testCreateKeepsNilEmptyInvisibleAndVisibleBodiesApplyable() throws {
    let values: [(Patch<String>, String?)] = [
      (.unset, nil), (.clear, nil), (.set(""), ""),
      (.set("\u{0000}\u{000b}\u{0085}\u{200b}\u{200c}\u{200d}\u{2028}\u{e007f}"), ""),
      (.set("  שָׁלוֹם\nمی\u{200c}خواهم 👩\u{200d}💻 e\u{0301}\t  "), "  שָׁלוֹם\nمی\u{200c}خواهم 👩\u{200d}💻 é\t  "),
      (.set("क्\u{200d}ष"), "क्\u{200d}ष"),
    ]
    for (patch, expected) in values {
      let fixture = try fixture()
      try create(fixture, body: patch)
      assertTextBytes(try localText(fixture, id: created, column: "body"), expected)
      let remote = try roundTrip(fixture, id: created)
      // Original Apply maps explicit "" to SQL NULL for the historical clear wire form.
      XCTAssertEqual(remote["body"], expected.flatMap { $0.isEmpty ? nil : .string($0) } ?? .null)
      assertTextBytes(try localText(fixture, id: target, column: "rich_content"), rich)
    }
  }

  public func testUpdateKeepsOmittedClearEmptyAndUnicodeSemanticsAndRichState() throws {
    let values: [(Patch<String>, String?)] = [
      (.unset, "Original notes"), (.clear, nil), (.set(""), ""),
      (.set("\u{200b}\u{200c}\u{200d}\u{2028}\u{e0001}"), ""),
      (.set("שָׁלוֹם\nمی\u{200c}خواهم 👩\u{200d}💻 e\u{0301}"), "שָׁלוֹם\nمی\u{200c}خواهم 👩\u{200d}💻 é"),
    ]
    for (patch, expected) in values {
      let fixture = try fixture()
      try update(fixture, body: patch, title: .set("Changed title"))
      assertTextBytes(try localText(fixture, id: target, column: "body"), expected)
      assertTextBytes(try localText(fixture, id: target, column: "rich_content"), rich)
      let remote = try roundTrip(fixture, id: target)
      XCTAssertEqual(remote["body"], expected.flatMap { $0.isEmpty ? nil : .string($0) } ?? .null)
      XCTAssertEqual(remote["rich_content"], .string(rich))
    }
  }

  public func testOriginalScalarAndEscapedByteLimitsRemainTypedAndAtomic() throws {
    let values: [(String, ValidationError)] = [
      (String(repeating: "x", count: 50_001), .tooLong(field: "body", max: 50_000, actual: 50_001)),
      (String(repeating: "😀", count: 30_001), .tooLong(field: "body", max: 120_000, actual: 120_004)),
    ]
    for (body, expected) in values {
      for isUpdate in [false, true] {
        let fixture = try fixture(), before = try snapshot(fixture.store)
        XCTAssertThrowsError(try isUpdate ? update(fixture, body: .set(body)) : create(fixture, body: .set(body))) { error in
          XCTAssertEqual(error as? ValidationError, expected)
        }
        XCTAssertTrue(try snapshot(fixture.store) == before)
      }
    }
  }

  public func testOriginalLengthAndByteBoundaryValuesStillRoundTrip() throws {
    for body in [String(repeating: "x", count: 50_000), String(repeating: "😀", count: 30_000)] {
      for isUpdate in [false, true] {
        let fixture = try fixture()
        if isUpdate { try update(fixture, body: .set(body)) } else { try create(fixture, body: .set(body)) }
        let id = isUpdate ? target : created
        XCTAssertEqual(try localText(fixture, id: id, column: "body"), body)
        XCTAssertEqual(try roundTrip(fixture, id: id)["body"], .string(body))
      }
    }
  }
}
