import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexWorkflow
import XCTest
import LorvexCloudNativeCore

/// Follow the original native Workflow -> Outbox -> Apply path for metadata.
public final class NativeOptionalMetadataInvariantTests: XCTestCase {
  private enum Field: String, CaseIterable { case aiNotes = "ai_notes", rawInput = "raw_input" }
  private let target = "019ad4b2-0000-7000-8000-000000000011"
  private let created = "019ad4b2-0000-7000-8000-000000000012"
  private let now = "2026-12-04T07:20:00.000Z"
  private let rich = #"{"schemaVersion":1,"source":"Checklist","plainText":"תוכן","snapshot":{"values":{"checked":true,"answer":"תשובה","count":3}}}"#
  private let invalidValues = [
    " \t\r\n ",
    "\u{00a0}\u{1680}\u{2000}\u{200a}\u{202f}\u{205f}\u{3000}",
    "\u{0000}\u{0085}\u{200b} \u{200c}\n\u{2028}\u{2029}\u{e007f}",
  ]
  private struct Fixture { let store: LorvexStore; let hlc: HlcSession }

  private func fixture() throws -> Fixture {
    let store = try Bootstrap.store()
    let hlc = HlcSession(handle: try NativeClock(deviceId: "native-metadata-fixture",
      date: Date(timeIntervalSince1970: 1_796_368_800)))
    try store.writer.write { db in
      try SyncCheckpoints.set(db, key: SyncCheckpoints.keyDeviceId, value: "native-metadata-fixture")
      try PreferenceRepo.setPreference(db, key: PreferenceKeys.prefTimezone,
        value: "\"UTC\"", version: hlc.nextVersionString(), now: now)
      _ = try SyncCheckpoints.getOrCreateDatabaseInstanceId(db,
        generate: { "019ad4b2-0000-7000-8000-000000000019" })
      _ = try TaskCreate.createTask(db, hlc: hlc, input: CreateTaskInput(id: target,
        task: .init(title: "Original task", body: .set("Original notes"),
          rawInput: .set("Original raw_input"), aiNotes: .set("Original ai_notes"))))
      try db.execute(sql: "UPDATE tasks SET rich_content = ? WHERE id = ?", arguments: [rich, target])
      XCTAssertEqual(try Outbox.enqueueAllLiveForFullResync(db).skipped, 0)
    }
    return Fixture(store: store, hlc: hlc)
  }

  private func snapshot(_ store: LorvexStore) throws -> [String: [String]] {
    try store.writer.read { db in
      let names = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")
      var result: [String: [String]] = [:]
      for name in names {
        let quoted = "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        result[name] = try Row.fetchAll(db, sql: "SELECT * FROM " + quoted)
          .map { Data($0.description.utf8).base64EncodedString() }.sorted()
      }
      return result
    }
  }

  private func write(_ fixture: Fixture, update: Bool, field: Field, value: Patch<String>,
    other: Patch<String> = .unset, clearRich: Bool = false) throws {
    let rawInput = field == .rawInput ? value : other
    let aiNotes = field == .aiNotes ? value : other
    if update {
      _ = try TaskUpdate.updateTask(fixture.store.writer, hlc: fixture.hlc,
        input: TaskUpdateInput(id: target, title: .set("Changed title"),
          richContent: clearRich ? .clear : .unset, rawInput: rawInput, aiNotes: aiNotes))
    } else {
      try fixture.store.writer.write { db in
        _ = try TaskCreate.createTask(db, hlc: fixture.hlc,
          input: CreateTaskInput(id: created, task: .init(title: "Created task",
            rawInput: rawInput, aiNotes: aiNotes)))
      }
    }
    try fixture.store.writer.write { db in
      XCTAssertEqual(try Outbox.enqueueAllLiveForFullResync(db).skipped, 0)
    }
  }

  private func localText(_ fixture: Fixture, id: String, column: String) throws -> String? {
    precondition(["body", "raw_input", "ai_notes", "rich_content", "title"].contains(column))
    return try fixture.store.writer.read { db in
      try String.fetchOne(db, sql: "SELECT " + column + " FROM tasks WHERE id = ?", arguments: [id])
    }
  }

  private func assertBytes(_ actual: String?, _ expected: String?,
    file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(actual.map { Array($0.utf8) } == expected.map { Array($0.utf8) },
      "Original text bytes differ", file: file, line: line)
  }

  private func roundTrip(_ fixture: Fixture, id: String) throws -> [String: JSONValue] {
    let envelopes = try fixture.store.writer.write { db in try Outbox.getPending(db).map(\.envelope) }
    let response = try NativeExecutor.execute(.init(envelopes: envelopes, action: "start_task",
      arguments: .init(id: id), now: now, timezone: "UTC"))
    guard case .object(let task) = response.result.task else {
      throw NSError(domain: "NativeOptionalMetadataInvariantTests", code: 1)
    }
    return task
  }

  private func assertInvalidMetadata(update: Bool) throws {
    for field in Field.allCases {
      for (index, value) in invalidValues.enumerated() {
        let fixture = try fixture(), control = try self.fixture(), before = try snapshot(fixture.store)
        var writeError: Error?
        do { try write(fixture, update: update, field: field, value: .set(value), clearRich: update) }
        catch { writeError = error }
        XCTAssertEqual(writeError as? ValidationError, .empty(field.rawValue), "\(field) case\(index)")
        XCTAssertTrue(try snapshot(fixture.store) == before,
          "Rejected write changed persisted row/outbox/database identity or HLC metadata")
        XCTAssertEqual(fixture.hlc.nextVersionString(), control.hlc.nextVersionString(),
          "Rejected write consumed a native HLC tick")
        assertBytes(try localText(fixture, id: target, column: "rich_content"), rich)
        var inboundError: Error?
        do { _ = try roundTrip(fixture, id: target) } catch { inboundError = error }
        print("NATIVE-METADATA \(update ? "update" : "create") \(field.rawValue) \(index): writer=\(writeError == nil ? "accepted" : "rejected"); originalApply=\(inboundError == nil ? "accepted" : "rejected")")
        if let inboundError { print("NATIVE-METADATA original inbound error: \(inboundError)") }
        XCTAssertNil(inboundError, "Rejected metadata must leave the existing snapshot applyable")
      }
    }
  }

  public func testCreateRejectsMetadataBeforePersistenceOutboxAndHlc() throws {
    try assertInvalidMetadata(update: false)
  }

  public func testUpdateRejectsMetadataBeforeChangingTitleRichStateOutboxAndHlc() throws {
    try assertInvalidMetadata(update: true)
  }

  public func testCreatePreservesNilClearEmptyInvisibleAndUnicodeMetadata() throws {
    let values: [(Patch<String>, String?)] = [
      (.unset, nil), (.clear, nil), (.set(""), ""),
      (.set("\u{0000}\u{000b}\u{0085}\u{200b}\u{200c}\u{200d}\u{2028}\u{e007f}"), ""),
      (.set("  שָׁלוֹם\nمی\u{200c}خواهم 👩\u{200d}💻 e\u{0301}\t  "), "  שָׁלוֹם\nمی\u{200c}خواهم 👩\u{200d}💻 é\t  "),
      (.set("क्\u{200d}ष"), "क्\u{200d}ष"),
    ]
    for field in Field.allCases {
      for (value, expected) in values {
        let fixture = try fixture()
        try write(fixture, update: false, field: field, value: value)
        assertBytes(try localText(fixture, id: created, column: field.rawValue), expected)
        XCTAssertEqual(try roundTrip(fixture, id: created)[field.rawValue],
          expected.flatMap { $0.isEmpty ? nil : .string($0) } ?? .null)
        assertBytes(try localText(fixture, id: target, column: "rich_content"), rich)
      }
    }
  }

  public func testUpdatePreservesOmittedClearEmptyUnicodeAndRichBytes() throws {
    for field in Field.allCases {
      let values: [(Patch<String>, String?)] = [
        (.unset, "Original \(field.rawValue)"), (.clear, nil), (.set(""), ""),
        (.set("\u{200b}\u{200c}\u{200d}\u{2028}\u{e0001}"), ""),
        (.set("שָׁלוֹם\nمی\u{200c}خواهم 👩\u{200d}💻 e\u{0301}"), "שָׁלוֹם\nمی\u{200c}خواهم 👩\u{200d}💻 é"),
      ]
      for (value, expected) in values {
        let fixture = try fixture()
        try write(fixture, update: true, field: field, value: value)
        assertBytes(try localText(fixture, id: target, column: field.rawValue), expected)
        assertBytes(try localText(fixture, id: target, column: "body"), "Original notes")
        assertBytes(try localText(fixture, id: target, column: "rich_content"), rich)
        let remote = try roundTrip(fixture, id: target)
        XCTAssertEqual(remote[field.rawValue], expected.flatMap { $0.isEmpty ? nil : .string($0) } ?? .null)
        XCTAssertEqual(remote["rich_content"], .string(rich))
      }
    }
  }

  public func testOriginalFieldLimitsAndErrorPriorityRemainAtomic() throws {
    let values: [(Field, String, Patch<String>, ValidationError)] = [
      (.aiNotes, String(repeating: " ", count: 50_001), .unset,
        .tooLong(field: "ai_notes", max: 50_000, actual: 50_001)),
      (.aiNotes, String(repeating: "😀", count: 20_001), .unset,
        .tooLong(field: "ai_notes", max: 80_000, actual: 80_004)),
      (.rawInput, String(repeating: " ", count: 2_001), .unset,
        .tooLong(field: "raw_input", max: 2_000, actual: 2_001)),
      (.aiNotes, " ", .set(String(repeating: "x", count: 2_001)),
        .tooLong(field: "raw_input", max: 2_000, actual: 2_001)),
    ]
    for (field, value, other, expected) in values {
      for update in [false, true] {
        let fixture = try fixture(), control = try self.fixture(), before = try snapshot(fixture.store)
        XCTAssertThrowsError(try write(fixture, update: update, field: field, value: .set(value), other: other)) {
          XCTAssertEqual($0 as? ValidationError, expected)
        }
        XCTAssertTrue(try snapshot(fixture.store) == before)
        XCTAssertEqual(fixture.hlc.nextVersionString(), control.hlc.nextVersionString())
      }
    }
  }

  public func testOriginalMaximumMetadataValuesStillRoundTrip() throws {
    let values: [(Field, String)] = [
      (.aiNotes, String(repeating: "x", count: 50_000)),
      (.aiNotes, String(repeating: "😀", count: 20_000)),
      (.rawInput, String(repeating: "漢", count: 2_000)),
    ]
    for (field, value) in values {
      for update in [false, true] {
        let fixture = try fixture()
        try write(fixture, update: update, field: field, value: .set(value))
        let id = update ? target : created
        assertBytes(try localText(fixture, id: id, column: field.rawValue), value)
        XCTAssertEqual(try roundTrip(fixture, id: id)[field.rawValue], .string(value))
      }
    }
  }
}
