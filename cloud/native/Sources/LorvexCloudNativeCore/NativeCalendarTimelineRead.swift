import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexWorkflow

public struct NativeCalendarTimelineReadResponse: Codable, Sendable {
  public let commandContract: String
  public let result: Result
  enum CodingKeys: String, CodingKey {
    case commandContract = "command_contract"
    case result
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
    public let from: String
    public let to: String
    /// Echo the caller's fallback frame; an original synced preference wins.
    public let requestTimezone: String
    public let status: Status
    public let events: [Event]?
    public let reason: Reason?
    enum CodingKeys: String, CodingKey {
      case from, to, status, events, reason
      case requestTimezone = "request_timezone"
    }
    public func encode(to encoder: any Encoder) throws {
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode(from, forKey: .from); try c.encode(to, forKey: .to)
      try c.encode(requestTimezone, forKey: .requestTimezone)
      try c.encode(status, forKey: .status)
      if let events { try c.encode(events, forKey: .events) }
      else { try c.encodeNil(forKey: .events) }
      if let reason { try c.encode(reason, forKey: .reason) }
      else { try c.encodeNil(forKey: .reason) }
    }
  }
  /// Projection only: the original query owns recurrence, visibility, identity,
  /// civil-time resolution and ordering. Source-row identity binds authored metadata.
  public struct Event: Codable, Sendable {
    public let id: String
    public let sourceRowID: String
    public let sourceVersion: String
    public let eventID: String
    public let seriesID: String?
    public let recurrenceInstanceDate: String?
    public let recurrenceGeneration: String?
    public let occurrenceState: String?
    public let title: String
    public let startDate: String
    public let startTime: String?
    public let endDate: String?
    public let endTime: String?
    public let allDay: Bool
    public let source: String
    public let location: String?
    enum CodingKeys: String, CodingKey {
      case id, title, source, location
      case sourceRowID = "source_row_id"
      case sourceVersion = "source_version"
      case eventID = "event_id"
      case seriesID = "series_id"
      case recurrenceInstanceDate = "recurrence_instance_date"
      case recurrenceGeneration = "recurrence_generation"
      case occurrenceState = "occurrence_state"
      case startDate = "start_date"
      case startTime = "start_time"
      case endDate = "end_date"
      case endTime = "end_time"
      case allDay = "all_day"
    }
    public func encode(to encoder: any Encoder) throws {
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode(id, forKey: .id); try c.encode(sourceRowID, forKey: .sourceRowID)
      try c.encode(sourceVersion, forKey: .sourceVersion); try c.encode(eventID, forKey: .eventID)
      try c.encode(title, forKey: .title); try c.encode(startDate, forKey: .startDate)
      try c.encode(allDay, forKey: .allDay); try c.encode(source, forKey: .source)
      let optional: [(CodingKeys, String?)] = [
        (.seriesID, seriesID), (.recurrenceInstanceDate, recurrenceInstanceDate),
        (.recurrenceGeneration, recurrenceGeneration), (.occurrenceState, occurrenceState),
        (.startTime, startTime), (.endDate, endDate), (.endTime, endTime), (.location, location)
      ]
      for (key, value) in optional {
        if let value { try c.encode(value, forKey: key) }
        else { try c.encodeNil(forKey: key) }
      }
    }
  }
}

/// The existing original store is disposable. This read never mints a clock,
/// fulfills a repair, exports an outbox, writes cloud data or mirrors a provider.
public enum NativeCalendarTimelineRead {
  public static let action = "read_calendar_timeline"
  public static let commandContract = "calendar_timeline_read_v1"

  public static func execute(_ request: NativeRequest) throws -> NativeCalendarTimelineReadResponse {
    guard request.action == action, request.commandContract == commandContract,
      !request.deviceId.isEmpty, request.deviceId.utf8.count <= SyncEnvelope.maxEnvelopeDeviceIdLen,
      request.envelopes.count <= 100_000, request.now == nil,
      request.snapshotScope == nil, request.observedVersions == nil,
      request.arguments.dependsOnId == nil,
      let from = IsoDate.parse(request.arguments.id), from.canonicalString == request.arguments.id,
      let rawTo = request.arguments.date, let to = IsoDate.parse(rawTo), to.canonicalString == rawTo,
      from.canonicalString <= to.canonicalString,
      let rawTimezone = request.timezone,
      let fallback = Timezone.normalizeProductTimezoneName(rawTimezone)
    else { throw NativeError.invalidRequest("invalid calendar timeline read contract") }
    var identities = Set<String>()
    for envelope in request.envelopes {
      guard [.calendarEvent, .calendarSeriesCutover, .preference].contains(envelope.entityType),
        envelope.entityType != .preference || envelope.entityId == PreferenceKeys.prefTimezone,
        identities.insert(envelope.entityType.asString + ":" + envelope.entityId).inserted
      else { throw NativeError.invalidRequest("calendar read requires unique captured calendar identities") }
      if case .failure = envelope.validate() {
        return response(from: from.canonicalString, to: rawTo, timezone: rawTimezone,
          status: .refused, reason: .invalidEnvelope)
      }
    }
    return try materialize(request.envelopes, from: from.canonicalString, to: rawTo,
      requestTimezone: rawTimezone, fallbackTimezone: fallback, in: Bootstrap.store())
  }

  private struct CompatibilityStop: Error {
    let reason: NativeCalendarTimelineReadResponse.Result.Reason
  }
  package static func materialize(
    _ envelopes: [SyncEnvelope], from: String, to: String,
    requestTimezone: String, fallbackTimezone: String, in store: LorvexStore
  ) throws -> NativeCalendarTimelineReadResponse {
    do {
      return try store.writer.write { db in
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
        // Original account preference and original timezone validation own the frame.
        // Unlike mutation hydration, the fallback does not create a preference row.
        let timezone = try WorkflowTimezone.activeTimezoneName(db) ?? fallbackTimezone
        let items = try CalendarTimelineQueries.getCalendarTimeline(db, from: from, to: to,
          accessMode: .off, anchorTimezone: timezone)
        var occurrenceIDs = Set<String>()
        let events = try items.map { item -> NativeCalendarTimelineReadResponse.Event in
          // A visible replacement uses its authored decision payload; a natural
          // occurrence (even with an inherit decision) uses the original master.
          let rowID = item.occurrenceState == .replacement ? item.id : item.eventId
          guard item.source == .canonical, occurrenceIDs.insert(item.id).inserted,
            let original = expected[EntityName.calendarEvent + ":" + rowID],
            original.operation == .upsert
          else { throw CompatibilityStop(reason: .reconciliationRequired) }
          return .init(id: item.id, sourceRowID: rowID,
            sourceVersion: original.version.syncVersionString, eventID: item.eventId,
            seriesID: item.seriesId, recurrenceInstanceDate: item.recurrenceInstanceDate,
            recurrenceGeneration: item.recurrenceGeneration, occurrenceState: item.occurrenceState?.rawValue,
            title: item.title, startDate: item.startDate.asString,
            startTime: item.startTime?.asString, endDate: item.endDate?.asString,
            endTime: item.endTime?.asString, allDay: item.allDay,
            source: item.source.rawValue, location: item.location)
        }
        return response(from: from, to: to, timezone: requestTimezone,
          status: .materialized, events: events)
      }
    } catch let stop as CompatibilityStop {
      return response(from: from, to: to, timezone: requestTimezone,
        status: .deferred, reason: stop.reason)
    } catch ApplyError.invalidPayload(_) {
      return response(from: from, to: to, timezone: requestTimezone,
        status: .refused, reason: .invalidPayload)
    }
    // SQLite, resource, query and every other process failure propagate.
  }
  private static func response(
    from: String, to: String, timezone: String,
    status: NativeCalendarTimelineReadResponse.Result.Status,
    events: [NativeCalendarTimelineReadResponse.Event]? = nil,
    reason: NativeCalendarTimelineReadResponse.Result.Reason? = nil
  ) -> NativeCalendarTimelineReadResponse {
    .init(commandContract: commandContract, result: .init(from: from, to: to,
      requestTimezone: timezone, status: status, events: events, reason: reason))
  }
}
