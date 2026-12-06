import Foundation
import GRDB
import LorvexCloudNativeCore
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexWorkflow
import Synchronization
import XCTest

public final class NativeJSONParseSessionTests: XCTestCase {
  public func testRepeatedValuesAndSyntaxFailuresKeepOriginalResults() {
    let inputs = ["{\"n\":1}", "{", "null", "true", "[1,2.0]"]
    let expected = inputs.map(JSONValue.parse)
    XCTAssertNotNil(expected[0])
    XCTAssertNil(expected[1])
    XCTAssertEqual(expected[2], .null)
    let session = JSONParseSession()
    defer { session.finish() }
    session.withScope {
      for _ in 0..<3 {
        for (raw, value) in zip(inputs, expected) {
          XCTAssertEqual(JSONParseSession.parse(raw), value)
          XCTAssertEqual(JSONParseSession.parse(raw), value)
        }
      }
    }
  }

  public func testCanonicallyEquivalentInputsKeepTheirExactUTF8Values() {
    let composed = "\"caf\u{00e9}\""
    let decomposed = "\"cafe\u{0301}\""
    XCTAssertEqual(composed, decomposed)
    XCTAssertNotEqual(Data(composed.utf8), Data(decomposed.utf8))
    let session = JSONParseSession()
    defer { session.finish() }
    session.withScope {
      for raw in [composed, composed, decomposed, decomposed, composed] {
        guard case .string(let value)? = JSONParseSession.parse(raw) else {
          return XCTFail("Original string must parse")
        }
        XCTAssertEqual(Data(value.utf8), Data(raw.dropFirst().dropLast().utf8))
      }
    }
  }

  public func testLexicalNumbersDuplicateKeysAndDepthMatchOriginalParser() {
    let atLimit = String(repeating: "[", count: 32) + "0" + String(repeating: "]", count: 32)
    let discardedDeep = "{\"a\":" + atLimit + ",\"a\":1}"
    let inputs = [
      "0", "-0", "1", "1.0", "1e0", "-0.0", "9223372036854775807",
      "18446744073709551615", "18446744073709551616", "1e999",
      "{\"a\":1,\"a\":2}", "[null,true,false,{\"a\":[1,2.0]}]", atLimit,
      discardedDeep, " \n{\"text\":\"שָׁלוֹם العربية 中文 😀\"}\t"
    ]
    let expected = inputs.map(JSONValue.parse)
    XCTAssertEqual(expected[2], .int(1))
    XCTAssertEqual(expected[3], .double(1))
    XCTAssertEqual(expected[4], .double(1))
    XCTAssertEqual(expected[7], .uint(UInt64.max))
    XCTAssertNil(expected[9])
    XCTAssertNil(expected[12])
    XCTAssertNil(expected[13], "Discarded duplicate values still undergo the original depth check")
    let session = JSONParseSession()
    defer { session.finish() }
    session.withScope {
      for (raw, value) in zip(inputs, expected) {
        XCTAssertEqual(JSONParseSession.parse(raw), value)
        XCTAssertEqual(JSONParseSession.parse(raw), value)
      }
      if case .double(let value)? = JSONParseSession.parse("-0.0") {
        XCTAssertEqual(value.bitPattern, (-0.0 as Double).bitPattern)
      } else {
        XCTFail("The original floating-point negative zero syntax must be preserved")
      }
    }
  }

  public func testMalformedUnicodeEscapesAndTrailingInputKeepOriginalRejection() {
    let invalid = [
      "\"\\ud800\"", "\"\\udc00\"", "\"\\ud800x\"", "\"\\uZZZZ\"",
      "\"\\ud800\\u0041\"", "\"line\nbreak\"", "true false", "[1,]", "{\"a\":}",
      "\"unterminated", "01", "1.", "1e", "-",
    ]
    for raw in invalid { XCTAssertNil(JSONParseSession.parse(raw), raw) }
    let valid = "\"\\ud83d\\ude00\""
    let expected = JSONValue.parse(valid)
    XCTAssertEqual(expected, .string("😀"))
    let session = JSONParseSession()
    defer { session.finish() }
    session.withScope {
      for raw in invalid {
        XCTAssertNil(JSONParseSession.parse(raw), raw)
        XCTAssertNil(JSONParseSession.parse(raw), raw)
      }
      XCTAssertEqual(JSONParseSession.parse(valid), expected)
      XCTAssertEqual(JSONParseSession.parse(valid), expected)
    }
  }

  public func testRawByteBoundaryAndOversizedInputsKeepOriginalResults() {
    let boundary = "\"" + String(repeating: "a", count: 65_534) + "\""
    let oversized = "\"" + String(repeating: "a", count: 65_535) + "\""
    XCTAssertEqual(boundary.utf8.count, 65_536)
    XCTAssertEqual(oversized.utf8.count, 65_537)
    let inputs = [boundary, oversized, "1", boundary, oversized]
    let expected = inputs.map(JSONValue.parse)
    XCTAssertTrue(expected.allSatisfy { $0 != nil })
    let session = JSONParseSession()
    defer { session.finish() }
    session.withScope {
      for (raw, value) in zip(inputs, expected) {
        XCTAssertEqual(JSONParseSession.parse(raw), value)
        XCTAssertEqual(JSONParseSession.parse(raw), value)
      }
    }
  }

  public func testReturnedNestedContainersCannotMutateTheRetainedValue() {
    let raw = "{\"rows\":[{\"title\":\"שָׁלוֹם\"}],\"text\":\"cafe\u{0301}\"}"
    let expected = JSONValue.parse(raw)
    let session = JSONParseSession()
    defer { session.finish() }
    session.withScope {
      guard case .object(var root)? = JSONParseSession.parse(raw),
        case .array(var rows)? = root["rows"],
        case .object(var row) = rows[0],
        case .string(var text)? = root["text"] else {
        return XCTFail("Original nested fixture must parse")
      }
      row["title"] = .string("Changed")
      rows[0] = .object(row)
      rows.append(.null)
      root["rows"] = .array(rows)
      text.append(" changed")
      root["text"] = .string(text)
      XCTAssertNotEqual(JSONValue.object(root), expected)
      XCTAssertEqual(JSONParseSession.parse(raw), expected)
      guard case .object(let unchanged)? = JSONParseSession.parse(raw),
        case .string(let retained)? = unchanged["text"] else {
        return XCTFail("Memo must retain its own value")
      }
      XCTAssertEqual(Data(retained.utf8), Data("cafe\u{0301}".utf8))
    }
  }

  public func testNestedThrowingScopesRestoreAndReleaseTheirSessions() {
    enum Probe: Error { case stopped }
    weak var firstReference: JSONParseSession?
    weak var secondReference: JSONParseSession?
    func run() throws {
      let first = JSONParseSession()
      firstReference = first
      defer { first.finish() }
      try first.withScope {
        XCTAssertEqual(JSONParseSession.parse("1"), .int(1))
        do {
          let second = JSONParseSession()
          secondReference = second
          defer { second.finish() }
          try second.withScope {
            XCTAssertEqual(JSONParseSession.parse("2"), .int(2))
            throw Probe.stopped
          }
        } catch {
            XCTAssertEqual(JSONParseSession.parse("1"), .int(1))
          throw error
        }
      }
    }
    XCTAssertThrowsError(try run())
    XCTAssertNil(firstReference)
    XCTAssertNil(secondReference)
    XCTAssertEqual(JSONParseSession.parse("3"), .int(3))
  }

  public func testFinishedSessionKeepsOriginalValuesAndRejections() {
    let session = JSONParseSession()
    let inputs = ["{\"ok\":true}", "null", "{", "\"caf\u{00e9}\"", "\"cafe\u{0301}\""]
    let expected = inputs.map(JSONValue.parse)
    session.withScope {
      XCTAssertEqual(JSONParseSession.parse(inputs[0]), expected[0])
      session.finish()
      for _ in 0..<2 {
        for (raw, value) in zip(inputs, expected) {
          XCTAssertEqual(JSONParseSession.parse(raw), value)
        }
      }
    }
    session.withScope {
      XCTAssertEqual(JSONParseSession.parse("2"), .int(2))
    }
  }

  public func testConcurrentIndependentScopesKeepTheirOwnRawValues() {
    let failures = Mutex<[Int]>([])
    DispatchQueue.concurrentPerform(iterations: 8) { index in
      let session = JSONParseSession()
      defer { session.finish() }
      let text = index.isMultiple(of: 2) ? "caf\u{00e9}" : "cafe\u{0301}"
      let raw = "\"\(text)\""
      session.withScope {
        for _ in 0..<20 {
          guard case .string(let value)? = JSONParseSession.parse(raw),
            Data(value.utf8) == Data(text.utf8) else {
            failures.withLock { $0.append(index) }
            return
          }
        }
      }
    }
    XCTAssertEqual(failures.withLock { $0 }, [])
  }

  public func testOtherDispatchQueueKeepsItsExactOriginalValues() {
    let session = JSONParseSession()
    defer { session.finish() }
    let done = DispatchSemaphore(value: 0)
    let exact = Mutex(false)
    session.withScope {
      XCTAssertEqual(JSONParseSession.parse("\"caf\u{00e9}\""), .string("caf\u{00e9}"))
      DispatchQueue.global().async {
        if case .string(let value)? = JSONParseSession.parse("\"cafe\u{0301}\"") {
          exact.withLock { $0 = Data(value.utf8) == Data("cafe\u{0301}".utf8) }
        }
        done.signal()
      }
      XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
      guard case .string(let value)? = JSONParseSession.parse("\"caf\u{00e9}\"") else {
        return XCTFail("Original value must remain valid on the hydration queue")
      }
      XCTAssertEqual(Data(value.utf8), Data("caf\u{00e9}".utf8))
    }
    XCTAssertTrue(exact.withLock { $0 })
  }

  public func testExplicitConcurrentUseOfOneSessionDoesNotMixEntries() {
    let session = JSONParseSession()
    defer { session.finish() }
    let failures = Mutex<[Int]>([])
    DispatchQueue.concurrentPerform(iterations: 8) { index in
      let text = index.isMultiple(of: 2) ? "caf\u{00e9}" : "cafe\u{0301}"
      let raw = "\"\(text)\""
      session.withScope {
        for _ in 0..<20 {
          guard case .string(let value)? = JSONParseSession.parse(raw),
            Data(value.utf8) == Data(text.utf8) else {
            failures.withLock { $0.append(index) }
            return
          }
        }
      }
    }
    XCTAssertEqual(failures.withLock { $0 }, [])
  }

  public func testOriginalApplyStillReadsCurrentRowsAndRollsBackValidationFailure() throws {
    let id = "019ad4b2-0000-7000-8000-000000000011"
    let now = "2026-11-27T00:00:00.000Z"
    let source = try Bootstrap.store()
    let clock = HlcSession(handle: try NativeClock(deviceId: "parse-fixture",
      date: Date(timeIntervalSince1970: 1_795_000_000)))
    let good: SyncEnvelope = try source.writer.write { db in
      try SyncCheckpoints.set(db, key: SyncCheckpoints.keyDeviceId, value: "parse-fixture")
      try PreferenceRepo.setPreference(db, key: PreferenceKeys.prefTimezone,
        value: "\"UTC\"", version: clock.nextVersionString(), now: now)
      _ = try TaskCreate.createTask(db, hlc: clock,
        input: CreateTaskInput(id: id, task: .init(title: "Original Apply fixture")))
      _ = try Outbox.enqueueAllLiveForFullResync(db)
      return try XCTUnwrap(Outbox.getPending(db).first { $0.envelope.entityType == .task }?.envelope)
    }
    var bad = good
    var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(good.payload.utf8)) as? [String: Any])
    payload["title"] = 42
    bad.payload = String(decoding: try JSONSerialization.data(withJSONObject: payload,
      options: [.sortedKeys]), as: UTF8.self)
    let target = try Bootstrap.store()
    let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())
    let session = JSONParseSession()
    defer { session.finish() }
    try target.writer.write { db in
      try session.withScope {
        XCTAssertEqual(try Apply.applyEnvelope(db, registry: registry, envelope: good), .applied)
        guard case .skipped = try Apply.applyEnvelope(db, registry: registry, envelope: good) else {
          return XCTFail("Repeated parse must not cache stateful Apply decisions")
        }
      }
    }
    XCTAssertThrowsError(try target.writer.write { db in
      try session.withScope {
        try db.execute(sql: "UPDATE tasks SET title = 'must roll back' WHERE id = ?", arguments: [id])
        _ = try Apply.applyEnvelope(db, registry: registry, envelope: bad)
      }
    })
    let title = try target.writer.read { db in
      try String.fetchOne(db, sql: "SELECT title FROM tasks WHERE id = ?", arguments: [id])
    }
    XCTAssertEqual(title, "Original Apply fixture")
  }
}
