import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexWorkflow

public struct NativeTaskTagsReadResponse: Codable, Sendable {
  public let commandContract: String
  public let result: Result
  enum CodingKeys: String, CodingKey { case commandContract = "command_contract", result }

  public struct Task: Codable, Sendable {
    public let id: String
    public let sourceVersion: String
    public let tags: [String]
    enum CodingKeys: String, CodingKey { case id, sourceVersion = "source_version", tags }
  }
  public struct Result: Codable, Sendable {
    public enum Status: String, Codable, Sendable { case materialized, deferred, refused }
    public enum Reason: String, Codable, Sendable {
      case schemaTooNew = "schema_too_new"
      case operationallyUnusableHlc = "operationally_unusable_hlc"
      case invalidEnvelope = "invalid_envelope"
      case invalidPayload = "invalid_payload"
      case reconciliationRequired = "reconciliation_required"
    }
    public let status: Status
    public let tasks: [Task]?
    public let reason: Reason?
    enum CodingKeys: String, CodingKey { case status, tasks, reason }
    public func encode(to encoder: any Encoder) throws {
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode(status, forKey: .status)
      if let tasks { try c.encode(tasks, forKey: .tasks) } else { try c.encodeNil(forKey: .tasks) }
      if let reason { try c.encode(reason, forKey: .reason) } else { try c.encodeNil(forKey: .reason) }
    }
  }
}

/// A captured tag read, without persistent repair, recurrence execution or a
/// second Unicode implementation. Only selected task roots and their list
/// parents accompany the tag catalog and selected edges; unrelated tasks are
/// never materialized. The original workflow query owns the final tag order.
public enum NativeTaskTagsRead {
  public static let action = "read_task_tags"
  public static let commandContract = "task_tags_read_v1"

  public static func execute(_ request: NativeRequest) throws -> NativeTaskTagsReadResponse {
    guard request.action == action, request.commandContract == commandContract,
      request.arguments.id == "captured_tasks", request.arguments.dependsOnId == nil,
      request.arguments.date == nil, request.now == nil, request.timezone == nil,
      request.snapshotScope == nil, request.observedVersions == nil,
      !request.deviceId.isEmpty, request.deviceId.utf8.count <= SyncEnvelope.maxEnvelopeDeviceIdLen,
      request.envelopes.count <= 100_000
    else { throw NativeError.invalidRequest("invalid task tags read contract") }
    let tasks = request.envelopes.filter { $0.entityType == .task }
    guard !tasks.isEmpty, tasks.allSatisfy({ $0.operation == .upsert }) else {
      throw NativeError.invalidRequest("task tags read requires captured live task roots")
    }
    let ids = Set(tasks.map(\.entityId))
    var identities = Set<String>()
    for envelope in request.envelopes {
      guard [.list, .task, .tag, .taskTag].contains(envelope.entityType),
        identities.insert(envelope.entityType.asString + ":" + envelope.entityId).inserted
      else { throw NativeError.invalidRequest("task tags read requires unique scoped identities") }
      if envelope.entityType == .taskTag {
        let pair = try CompositeEdge.splitCompositeEdgeId(envelope.entityId).get()
        guard ids.contains(pair.0) else { throw NativeError.invalidRequest("edge is outside captured tasks") }
      }
      if case .failure = envelope.validate() { return response(.refused, reason: .invalidEnvelope) }
    }
    return try materialize(request.envelopes, in: Bootstrap.store())
  }

  private struct CompatibilityStop: Error { let reason: NativeTaskTagsReadResponse.Result.Reason }

  /// Production always supplies a fresh original store; the package seam permits
  /// actual database-failure coverage without replacing the Apply/query engine.
  package static func materialize(_ envelopes: [SyncEnvelope], in store: LorvexStore)
    throws -> NativeTaskTagsReadResponse {
    do {
      return try store.writer.write { db in
        let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())
        let order = Dictionary(uniqueKeysWithValues:
          EntityKind.topologicalEntityOrder.enumerated().map { ($0.element, $0.offset) })
        var pending = envelopes.sorted {
          let a = order[$0.entityType.asString] ?? Int.max
          let b = order[$1.entityType.asString] ?? Int.max
          if a != b { return a < b }
          if $0.version != $1.version { return $0.version < $1.version }
          return $0.entityId < $1.entityId
        }
        let parsing = JSONParseSession()
        defer { parsing.finish() }
        try parsing.withScope {
          while !pending.isEmpty {
            var deferred: [SyncEnvelope] = []
            for envelope in pending {
              switch try Apply.applyEnvelope(db, registry: registry, envelope: envelope) {
              case .applied: break
              case .skipped:
                guard envelope.operation == .delete else {
                  throw CompatibilityStop(reason: .reconciliationRequired)
                }
              case .deferred(let reason):
                switch reason {
                case .missingDependency: deferred.append(envelope)
                case .schemaTooNew: throw CompatibilityStop(reason: .schemaTooNew)
                case .operationallyUnusableHlc: throw CompatibilityStop(reason: .operationallyUnusableHlc)
                default: throw CompatibilityStop(reason: .reconciliationRequired)
                }
              case .repairRequired, .remapped: throw CompatibilityStop(reason: .reconciliationRequired)
              }
            }
            guard deferred.count < pending.count else { throw CompatibilityStop(reason: .reconciliationRequired) }
            pending = deferred
          }
        }
        // Apply may legitimately merge tag identities or repair a task. A read
        // cannot publish that uncommitted reconciliation as captured cloud truth.
        let tables: [(EntityKind, String, String)] = [
          (.list, "lists", "id"), (.task, "tasks", "id"), (.tag, "tags", "id"),
          (.taskTag, "task_tags", "task_id || ':' || tag_id")]
        for (kind, table, key) in tables {
          let captured = envelopes.filter { $0.entityType == kind && $0.operation == .upsert }
          let expected = Dictionary(uniqueKeysWithValues: captured.map { ($0.entityId, $0.version.syncVersionString) })
          let rows = try Row.fetchAll(db, sql: "SELECT \(key) AS id, version FROM \(table)")
          let relevant = rows.filter { row in
            let id: String = row["id"]
            return !(kind == .list && id == "inbox" && expected[id] == nil)
          }
          guard relevant.count == expected.count, relevant.allSatisfy({ row in
            let id: String = row["id"], version: String = row["version"]
            return expected[id] == version
          }) else { throw CompatibilityStop(reason: .reconciliationRequired) }
        }
        for envelope in envelopes where envelope.operation == .delete {
          guard try Tombstone.getTombstone(db, entityType: envelope.entityType.asString,
            entityId: envelope.entityId)?.version == envelope.version.syncVersionString
          else { throw CompatibilityStop(reason: .reconciliationRequired) }
        }
        guard try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_outbox") == 0 else {
          throw CompatibilityStop(reason: .reconciliationRequired)
        }
        let tasks = try envelopes.filter { $0.entityType == .task }.map { envelope in
          NativeTaskTagsReadResponse.Task(id: envelope.entityId, sourceVersion: envelope.version.syncVersionString,
            tags: try TaskUpdateTags.findTaskTags(db, taskId: TaskId.parse(envelope.entityId).get()))
        }
        return response(.materialized, tasks: tasks)
      }
    } catch let stop as CompatibilityStop { return response(.deferred, reason: stop.reason) }
    catch ApplyError.invalidPayload(_) { return response(.refused, reason: .invalidPayload) }
    // Resource, SQLite and every other failure propagate through the existing
    // process boundary; none select a raw-order compatibility success.
  }

  private static func response(_ status: NativeTaskTagsReadResponse.Result.Status,
    tasks: [NativeTaskTagsReadResponse.Task]? = nil,
    reason: NativeTaskTagsReadResponse.Result.Reason? = nil) -> NativeTaskTagsReadResponse {
    .init(commandContract: commandContract, result: .init(status: status, tasks: tasks, reason: reason))
  }
}
