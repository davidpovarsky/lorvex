import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexWorkflow
import XCTest
import LorvexCloudNativeCore

/// Public original Apply/repair controls; no alternate engine or test seam.
public final class NativeRolloverHydrationTests: XCTestCase {
  private let parentId = "019ad4b2-0000-7000-8000-000000000081"
  private let otherId = "019ad4b2-0000-7000-8000-000000000082"
  private let now = "2026-11-23T12:00:00Z"
  private let registry = EntityApplierRegistry(
    appliers: EntityApplierRegistry.defaultEntityAppliers())
  private enum Probe: Error { case rollback }

  private func fixture(recurring: Bool, id: String? = nil) throws -> [SyncEnvelope] {
    let store = try Bootstrap.store()
    let session = HlcSession(handle: try NativeClock(
      deviceId: "rollover-hydration-fixture",
      date: Date(timeIntervalSince1970: 1_793_534_400)))
    return try store.writer.write { db in
      try SyncCheckpoints.set(db, key: SyncCheckpoints.keyDeviceId,
        value: "rollover-hydration-fixture")
      try PreferenceRepo.setPreference(db, key: PreferenceKeys.prefTimezone,
        value: "\"UTC\"", version: session.nextVersionString(), now: now)
      let input = TaskCreateInput(title: "משימה מקורית — العربية",
        dueDate: .set("2026-11-23"),
        recurrenceJson: recurring ? .set(#"{"FREQ":"DAILY","INTERVAL":1}"#) : .clear,
        plannedDate: .set("2026-11-23"))
      _ = try TaskCreate.createTask(db, hlc: session,
        input: CreateTaskInput(id: id ?? parentId, task: input))
      _ = try Outbox.enqueueAllLiveForFullResync(db)
      return try Outbox.getPending(db).map(\.envelope)
    }
  }

  private func completed() throws -> (
    initial: SyncEnvelope, parent: SyncEnvelope, child: SyncEnvelope
  ) {
    let initial = try fixture(recurring: true)
    let response = try NativeExecutor.execute(.init(
      envelopes: initial, action: "complete_task", arguments: .init(id: parentId),
      now: now, timezone: "UTC"))
    return (
      try XCTUnwrap(initial.first { $0.entityType == .task && $0.entityId == parentId }),
      try XCTUnwrap(response.envelopes.first {
        $0.entityType == .task && $0.entityId == parentId
      }),
      try XCTUnwrap(response.envelopes.first {
        $0.entityType == .task && $0.entityId != parentId
      }))
  }

  private func clock(after envelope: SyncEnvelope, milliseconds: Int64) throws -> Hlc {
    try Hlc(physicalMs: UInt64(Int64(envelope.version.physicalMs) + milliseconds),
      counter: 0, deviceSuffix: envelope.version.deviceSuffix)
  }

  private func changing(
    _ envelope: SyncEnvelope, version: Hlc, fields: [String: JSONValue]
  ) throws -> SyncEnvelope {
    guard case .object(var object)? = JSONValue.parse(envelope.payload) else {
      throw NativeError.invalidRequest("test requires a canonical object")
    }
    for (key, value) in fields { object[key] = value }
    object["version"] = .string(version.description)
    var result = envelope
    result.version = version
    result.payload = try SyncCanonicalize.canonicalizeJSON(.object(object))
    XCTAssertTrue(try SyncPayloadTransportValidation.violations(for: result).isEmpty)
    return result
  }

  private func ended(_ parent: SyncEnvelope, milliseconds: Int64 = 10) throws -> SyncEnvelope {
    let next = try clock(after: parent, milliseconds: milliseconds)
    return try changing(parent, version: next, fields: [
      "lifecycle_version": .string(next.description),
      "schedule_version": .string(next.description),
      "recurrence": .null,
      "recurrence_rollover_state": .string("ended"),
      "recurrence_successor_id": .null,
    ])
  }

  private func apply(_ db: Database, _ envelope: SyncEnvelope) throws -> ApplyResult {
    try Apply.applyEnvelope(db, registry: registry, envelope: envelope)
  }

  private func field(_ db: Database, _ name: String, id: String) throws -> String? {
    // Column names are fixed test literals, never payload data.
    try String.fetchOne(db, sql: "SELECT \(name) FROM tasks WHERE id = ?", arguments: [id])
  }

  private func requireRepair(_ result: ApplyResult, taskId: String) throws {
    guard case .repairRequired(let obligation) = result,
      case .propagateTaskRollover(let targets, _) = obligation else {
      return XCTFail("original rollover must return its typed repair obligation")
    }
    XCTAssertTrue(targets.contains {
      if case .taskUpsert(let id, _) = $0 { return id == taskId }
      return false
    })
  }

  public func testOrdinaryRowsRebindWithoutInventingSuccessorsOrChangingOtherRows() throws {
    let first = try XCTUnwrap(try fixture(recurring: false).first {
      $0.entityType == .task && $0.entityId == parentId
    })
    let second = try XCTUnwrap(try fixture(recurring: false, id: otherId).first {
      $0.entityType == .task && $0.entityId == otherId
    })
    for store in [try Bootstrap.store(), try Bootstrap.store()] {
      try store.writer.write { db in
        XCTAssertEqual(try apply(db, first), .applied)
        XCTAssertEqual(try apply(db, second), .applied)
        for (index, envelope) in [second, first, second, first].enumerated() {
          let version = try clock(after: envelope, milliseconds: Int64(index + 1))
          let title = "עריכה \(index) 🧭 e\u{301}"
          let changed = try changing(envelope, version: version, fields: [
            "title": .string(title), "content_version": .string(version.description),
          ])
          XCTAssertEqual(try apply(db, changed), .applied)
          XCTAssertEqual(try field(db, "title", id: envelope.entityId), title)
          XCTAssertEqual(try field(db, "status", id: envelope.entityId), "open")
          XCTAssertEqual(try field(db, "planned_date", id: envelope.entityId), "2026-11-23")
          XCTAssertEqual(try field(db, "recurrence_rollover_state", id: envelope.entityId), "none")
          XCTAssertNil(try field(db, "spawned_from", id: envelope.entityId))
          XCTAssertNil(try field(db, "recurrence_successor_id", id: envelope.entityId))
        }
        XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM tasks"), 2)
      }
    }
  }

  public func testLateDescendantWithoutParentPointerStillCancelsAndRollsBackAtomically() throws {
    let values = try completed()
    let endedParent = try ended(values.parent)
    let store = try Bootstrap.store()
    try store.writer.write { db in
      // The same parent first has no descendants or pointer. Later writes on
      // this connection must be visible to every prepared existence query.
      XCTAssertEqual(try apply(db, values.initial), .applied)
      XCTAssertEqual(try apply(db, values.parent), .applied)
      XCTAssertEqual(try apply(db, values.child), .applied)
      XCTAssertThrowsError(try StoreTransactions.withSavepoint(db, "rollover_probe") { db in
        try requireRepair(apply(db, endedParent), taskId: values.child.entityId)
        XCTAssertEqual(try field(db, "status", id: values.child.entityId), "cancelled")
        XCTAssertNil(try field(db, "recurrence_successor_id", id: parentId))
        throw Probe.rollback
      }) { error in
        guard case Probe.rollback = error else { return XCTFail("unexpected error: \(error)") }
      }
      XCTAssertEqual(try field(db, "status", id: values.child.entityId), "open")
      XCTAssertEqual(try field(db, "recurrence_rollover_state", id: parentId), "authorized")
      XCTAssertEqual(try field(db, "recurrence_successor_id", id: parentId), values.child.entityId)
      try requireRepair(apply(db, endedParent), taskId: values.child.entityId)
      XCTAssertEqual(try field(db, "status", id: values.child.entityId), "cancelled")
      XCTAssertEqual(try field(db, "spawned_from", id: values.child.entityId), parentId)
      XCTAssertEqual(try field(db, "recurrence_rollover_state", id: parentId), "ended")
    }
  }

  public func testParentReleaseDoesNotInventCancellationForDetachedSuccessor() throws {
    let values = try completed()
    let next = try clock(after: values.parent, milliseconds: 10)
    let releasedParent = try changing(values.parent, version: next, fields: [
      "lifecycle_version": .string(next.description),
      "recurrence_rollover_state": .string("ended"),
      "recurrence_successor_id": .null,
    ])
    let store = try Bootstrap.store()
    try store.writer.write { db in
      XCTAssertEqual(try apply(db, values.initial), .applied)
      XCTAssertEqual(try apply(db, values.parent), .applied)
      XCTAssertEqual(try apply(db, values.child), .applied)
      XCTAssertEqual(try apply(db, releasedParent), .applied)
      XCTAssertEqual(try field(db, "status", id: values.child.entityId), "open")
      XCTAssertEqual(try field(db, "recurrence_rollover_state", id: parentId), "ended")
      XCTAssertNil(try field(db, "recurrence_successor_id", id: parentId))
    }
  }

  public func testMissingSuccessorPointerRetainsOriginalTombstoneAuthority() throws {
    let values = try completed()
    for newer in [false, true] {
      let store = try Bootstrap.store()
      try store.writer.write { db in
        let version = try clock(after: values.parent, milliseconds: newer ? 5 : -1)
        let deleted = SyncEnvelope(entityType: .task, entityId: values.child.entityId,
          operation: .delete, version: version,
          payloadSchemaVersion: LorvexVersion.payloadSchemaVersion,
          payload: try SyncCanonicalize.canonicalizeJSON(
            .object(["version": .string(version.description)])), deviceId: "rollover-delete")
        XCTAssertEqual(try apply(db, deleted), .applied)
        let result = try apply(db, values.parent)
        if newer {
          try requireRepair(result, taskId: parentId)
          XCTAssertEqual(try field(db, "recurrence_rollover_state", id: parentId), "ended")
          XCTAssertNil(try field(db, "recurrence_successor_id", id: parentId))
          XCTAssertEqual(try field(db, "lifecycle_version", id: parentId), version.description)
        } else {
          XCTAssertEqual(result, .applied)
          XCTAssertEqual(try field(db, "recurrence_rollover_state", id: parentId), "authorized")
          XCTAssertEqual(try field(db, "recurrence_successor_id", id: parentId), values.child.entityId)
          XCTAssertEqual(try apply(db, values.child), .applied)
          XCTAssertEqual(try field(db, "status", id: values.child.entityId), "open")
          XCTAssertNil(try Tombstone.getTombstone(
            db, entityType: "task", entityId: values.child.entityId))
        }
      }
    }
  }

  public func testAdvancedDescendantIsPreservedAndRerootedWithoutParentPointer() throws {
    let values = try completed()
    let advancedVersion = try clock(after: values.parent, milliseconds: 30)
    let advanced = try changing(values.child, version: advancedVersion, fields: [
      "title": .string("עריכה עצמאית — محفوظ"),
      "content_version": .string(advancedVersion.description),
    ])
    let store = try Bootstrap.store()
    try store.writer.write { db in
      XCTAssertEqual(try apply(db, values.parent), .applied)
      XCTAssertEqual(try apply(db, advanced), .applied)
      try requireRepair(apply(db, ended(values.parent)), taskId: values.child.entityId)
      XCTAssertEqual(try field(db, "title", id: values.child.entityId), "עריכה עצמאית — محفوظ")
      XCTAssertEqual(try field(db, "status", id: values.child.entityId), "open")
      XCTAssertNil(try field(db, "spawned_from", id: values.child.entityId))
      XCTAssertNil(try field(db, "spawned_from_version", id: values.child.entityId))
      XCTAssertEqual(try field(db, "content_version", id: values.child.entityId),
        advancedVersion.description)
      XCTAssertEqual(try field(db, "version", id: values.child.entityId), advancedVersion.description)
    }
  }
}
