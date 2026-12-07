import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync

/// A read acknowledgment can return only an order of captured identities.
/// It cannot export payloads, repair envelopes, newly authored clocks or mutations.
public struct NativeHabitOrderReadResponse: Codable, Sendable, Equatable {
  public let commandContract: String
  public let result: Result

  public struct Result: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable { case materialized, deferred, refused }
    public enum Reason: String, Codable, Sendable {
      case schemaTooNew = "schema_too_new"
      case operationallyUnusableHlc = "operationally_unusable_hlc"
      case invalidEnvelope = "invalid_envelope"
      case invalidPayload = "invalid_payload"
      case reconciliationRequired = "reconciliation_required"
    }
    public let date: String
    public let status: Status
    public let orderedIDs: [String]?
    public let reason: Reason?

    enum CodingKeys: String, CodingKey {
      case date, status, reason
      case orderedIDs = "ordered_ids"
    }
    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(date, forKey: .date)
      try container.encode(status, forKey: .status)
      if let orderedIDs { try container.encode(orderedIDs, forKey: .orderedIDs) }
      else { try container.encodeNil(forKey: .orderedIDs) }
      if let reason { try container.encode(reason, forKey: .reason) }
      else { try container.encodeNil(forKey: .reason) }
    }
  }

  enum CodingKeys: String, CodingKey {
    case commandContract = "command_contract"
    case result
  }
}

/// Materialize only captured active habit roots through the original Apply path.
/// The ephemeral store owns Unicode hygiene and lookup-key collision semantics.
/// No task, completion, preference, outbox replay or persistent database is involved.
public enum NativeHabitOrderRead {
  public static let action = "read_habit_order"
  public static let commandContract = "habit_order_read_v1"

  public static func execute(_ request: NativeRequest) throws -> NativeHabitOrderReadResponse {
    guard request.action == action, request.commandContract == commandContract,
      !request.deviceId.isEmpty,
      request.deviceId.utf8.count <= SyncEnvelope.maxEnvelopeDeviceIdLen,
      request.envelopes.count <= 100_000,
      request.snapshotScope == nil, request.observedVersions == nil,
      request.now == nil, request.timezone == nil,
      request.arguments.dependsOnId == nil, request.arguments.date == nil,
      let parsed = IsoDate.parse(request.arguments.id),
      parsed.canonicalString == request.arguments.id
    else { throw NativeError.invalidRequest("invalid habit order read contract") }

    var ids = Set<String>()
    for envelope in request.envelopes {
      guard envelope.entityType == .habit, envelope.operation == .upsert,
        ids.insert(envelope.entityId).inserted
      else { throw NativeError.invalidRequest("habit order requires unique captured habit roots") }
      if case .failure = envelope.validate() {
        return response(date: parsed.canonicalString, status: .refused, reason: .invalidEnvelope)
      }
    }
    let store = try Bootstrap.store()
    return try materialize(request.envelopes, date: parsed.canonicalString, in: store)
  }

  private struct CompatibilityStop: Error {
    let reason: NativeHabitOrderReadResponse.Result.Reason
  }

  /// Package-local fault seam; production always supplies a new original store.
  package static func materialize(
    _ envelopes: [SyncEnvelope], date: String, in store: LorvexStore
  ) throws -> NativeHabitOrderReadResponse {
    do {
      return try store.writer.write { db in
        let registry = EntityApplierRegistry(
          appliers: EntityApplierRegistry.defaultEntityAppliers())
        let expected = Dictionary(uniqueKeysWithValues:
          envelopes.map { ($0.entityId, $0.version.syncVersionString) })
        for envelope in envelopes {
          switch try Apply.applyEnvelope(db, registry: registry, envelope: envelope) {
          case .applied:
            break
          case .deferred(let reason):
            switch reason {
            case .schemaTooNew:
              throw CompatibilityStop(reason: .schemaTooNew)
            case .operationallyUnusableHlc:
              throw CompatibilityStop(reason: .operationallyUnusableHlc)
            default:
              throw CompatibilityStop(reason: .reconciliationRequired)
            }
          case .repairRequired, .remapped, .skipped:
            throw CompatibilityStop(reason: .reconciliationRequired)
          }
        }

        // Exact original SwiftLorvexCoreService.loadHabitsSnapshot ordering.
        // Names are the original ApplyHabit materialization, never raw JSON or
        // a JavaScript locale/casefold approximation.
        let rows = try Row.fetchAll(db, sql: """
          SELECT id, version FROM habits WHERE archived = ?
          ORDER BY position ASC, name COLLATE NOCASE ASC, id ASC
          """, arguments: [0])
        let ids: [String] = rows.map { $0["id"] }
        let pending = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox") ?? 0
        guard rows.count == expected.count, Set(ids) == Set(expected.keys),
          rows.allSatisfy({ row in
            let id: String = row["id"]
            let version: String = row["version"]
            return expected[id] == version
          }), pending == 0
        else {
          // Original collision merging may change identities/content/version.
          // Roll back this disposable materialization. A read must not invent
          // a mapping or publish an uncommitted repair as cloud truth.
          throw CompatibilityStop(reason: .reconciliationRequired)
        }
        return response(date: date, status: .materialized, orderedIDs: ids)
      }
    } catch let stop as CompatibilityStop {
      return response(date: date, status: .deferred, reason: stop.reason)
    } catch ApplyError.invalidPayload(_) {
      return response(date: date, status: .refused, reason: .invalidPayload)
    }
    // Database, resource and every other failure propagate unchanged.
  }

  private static func response(
    date: String, status: NativeHabitOrderReadResponse.Result.Status,
    orderedIDs: [String]? = nil,
    reason: NativeHabitOrderReadResponse.Result.Reason? = nil
  ) -> NativeHabitOrderReadResponse {
    NativeHabitOrderReadResponse(commandContract: commandContract,
      result: .init(date: date, status: status, orderedIDs: orderedIDs, reason: reason))
  }
}
