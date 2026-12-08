import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync

/// One original Apply/identity/outbox boundary shared by canonical calendar reads.
/// No clock generation, repair fulfillment, provider mirrors or persistent writes.
enum NativeCalendarReadStore {
  struct CompatibilityStop: Error {
    let reason: NativeCalendarTimelineReadResponse.Result.Reason
  }

  static func withCaptured<Result>(
    _ envelopes: [SyncEnvelope], in store: LorvexStore,
    read: (Database, [String: SyncEnvelope]) throws -> Result
  ) throws -> Result {
    try store.writer.write { db in
        let registry = EntityApplierRegistry(appliers: EntityApplierRegistry.defaultEntityAppliers())
        // Same original dependency authority as NativeExecutor.hydrate, with no
        // repair fulfillment or clock generation permitted on a read.
        let order = Dictionary(uniqueKeysWithValues:
          EntityKind.topologicalEntityOrder.enumerated().map { ($0.element, $0.offset) })
        var pending = envelopes.sorted {
          let left = order[$0.entityType.asString] ?? Int.max
          let right = order[$1.entityType.asString] ?? Int.max
          return left == right ? $0.version < $1.version : left < right
        }
        let parsing = JSONParseSession()
        defer { parsing.finish() }
        try parsing.withScope {
          while !pending.isEmpty {
            var deferred: [SyncEnvelope] = []
            for envelope in pending {
              switch try Apply.applyEnvelope(db, registry: registry, envelope: envelope) {
              case .applied: break
              case .deferred(let reason):
                switch reason {
                case .missingDependency: deferred.append(envelope)
                case .schemaTooNew: throw CompatibilityStop(reason: .schemaTooNew)
                case .operationallyUnusableHlc: throw CompatibilityStop(reason: .operationallyUnusableHlc)
                default: throw CompatibilityStop(reason: .reconciliationRequired)
                }
              case .repairRequired, .remapped, .skipped:
                throw CompatibilityStop(reason: .reconciliationRequired)
              }
            }
            guard deferred.count < pending.count else {
              throw CompatibilityStop(reason: .reconciliationRequired)
            }
            pending = deferred
          }
        }
        let expected = Dictionary(uniqueKeysWithValues: envelopes.map {
          ($0.entityType.asString + ":" + $0.entityId, $0)
        })
        let tables: [(EntityKind, String, String)] = [
          (.calendarEvent, "calendar_events", "id"),
          (.calendarSeriesCutover, "calendar_series_cutovers", "id"),
          (.preference, "preferences", "key")
        ]
        for (kind, table, key) in tables {
          let rows = try Row.fetchAll(db, sql: "SELECT \(key) AS id, version FROM \(table)" +
            (kind == .preference ? " WHERE key = 'timezone'" : ""))
          let captured = envelopes.filter { $0.entityType == kind && $0.operation == .upsert }
          guard rows.count == captured.count, rows.allSatisfy({ row in
            let id: String = row["id"], version: String = row["version"]
            let original = expected[kind.asString + ":" + id]
            return original?.operation == .upsert && original?.version.syncVersionString == version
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
        return try read(db, expected)
    }
  }
}
