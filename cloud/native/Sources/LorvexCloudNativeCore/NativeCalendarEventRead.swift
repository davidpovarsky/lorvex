import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync

public struct NativeCalendarEventReadResponse: Codable, Sendable {
  public let commandContract: String
  public let result: Result
  enum CodingKeys: String, CodingKey {
    case commandContract = "command_contract"
    case result
  }
  public struct Result: Codable, Sendable {
    public typealias Status = NativeCalendarTimelineReadResponse.Result.Status
    public typealias Reason = NativeCalendarTimelineReadResponse.Result.Reason
    public let id: String
    public let sourceVersion: String?
    public let status: Status
    public let event: Event?
    public let reason: Reason?
    enum CodingKeys: String, CodingKey {
      case id, status, event, reason
      case sourceVersion = "source_version"
    }
    public func encode(to encoder: any Encoder) throws {
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode(id, forKey: .id); try c.encode(status, forKey: .status)
      if let sourceVersion { try c.encode(sourceVersion, forKey: .sourceVersion) }
      else { try c.encodeNil(forKey: .sourceVersion) }
      if let event { try c.encode(event, forKey: .event) }
      else { try c.encodeNil(forKey: .event) }
      if let reason { try c.encode(reason, forKey: .reason) }
      else { try c.encodeNil(forKey: .reason) }
    }
  }
  /// Same nine semantic fields as the original row deserializer and Hanlin
  /// eventData. No occurrence expansion or timezone conversion is appropriate
  /// for the original stored-event getter.
  public struct Event: Codable, Sendable {
    public let id: String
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
      case startDate = "start_date"
      case startTime = "start_time"
      case endDate = "end_date"
      case endTime = "end_time"
      case allDay = "all_day"
    }
    public func encode(to encoder: any Encoder) throws {
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode(id, forKey: .id); try c.encode(title, forKey: .title)
      try c.encode(startDate, forKey: .startDate)
      try c.encode(allDay, forKey: .allDay); try c.encode(source, forKey: .source)
      for (key, value) in [(CodingKeys.startTime, startTime), (.endDate, endDate),
        (.endTime, endTime), (.location, location)] {
        if let value { try c.encode(value, forKey: key) }
        else { try c.encodeNil(forKey: key) }
      }
    }
  }
}

/// The original public getter owns canonical visibility. Raw stored decisions
/// remain available to the original mutation/sync paths, never to this adapter.
public enum NativeCalendarEventRead {
  public static let action = "read_calendar_event"
  public static let commandContract = "calendar_event_read_v1"

  public static func execute(_ request: NativeRequest) throws -> NativeCalendarEventReadResponse {
    guard request.action == action, request.commandContract == commandContract,
      !request.deviceId.isEmpty, request.deviceId.utf8.count <= SyncEnvelope.maxEnvelopeDeviceIdLen,
      request.envelopes.count <= 100_000, request.now == nil, request.timezone == nil,
      request.snapshotScope == nil, request.observedVersions == nil,
      request.arguments.dependsOnId == nil, request.arguments.date == nil,
      !request.arguments.id.isEmpty, request.arguments.id.utf8.count <= 128
    else { throw NativeError.invalidRequest("invalid calendar event read contract") }
    let id = request.arguments.id
    let version = request.envelopes.first {
      $0.entityType == .calendarEvent && $0.entityId == id
    }?.version.syncVersionString
    var identities = Set<String>()
    for envelope in request.envelopes {
      guard [.calendarEvent, .calendarSeriesCutover].contains(envelope.entityType),
        identities.insert(envelope.entityType.asString + ":" + envelope.entityId).inserted
      else { throw NativeError.invalidRequest("event read requires unique captured calendar identities") }
      if case .failure = envelope.validate() {
        return response(id: id, version: version, status: .refused, reason: .invalidEnvelope)
      }
    }
    return try materialize(request.envelopes, id: id, in: Bootstrap.store())
  }

  package static func materialize(
    _ envelopes: [SyncEnvelope], id: String, in store: LorvexStore
  ) throws -> NativeCalendarEventReadResponse {
    let original = envelopes.first { $0.entityType == .calendarEvent && $0.entityId == id }
    let version = original?.version.syncVersionString
    do {
      return try NativeCalendarReadStore.withCaptured(envelopes, in: store) { db, _ in
        let row = try CalendarTimelineQueries.getCalendarEvent(db, id: id)
        guard row == nil || original?.operation == .upsert else {
          throw NativeCalendarReadStore.CompatibilityStop(reason: .reconciliationRequired)
        }
        let event = row.map { row in
          NativeCalendarEventReadResponse.Event(
            id: row.id, title: row.title, startDate: row.startDate.asString,
            startTime: row.startTime?.asString, endDate: row.endDate?.asString,
            endTime: row.endTime?.asString, allDay: row.allDay,
            source: "canonical", location: row.location)
        }
        return response(id: id, version: version, status: .materialized, event: event)
      }
    } catch let stop as NativeCalendarReadStore.CompatibilityStop {
      return response(id: id, version: version, status: .deferred, reason: stop.reason)
    } catch ApplyError.invalidPayload(_) {
      return response(id: id, version: version, status: .refused, reason: .invalidPayload)
    }
    // SQLite, query, resource and every other process failure propagate.
  }

  private static func response(
    id: String, version: String?, status: NativeCalendarEventReadResponse.Result.Status,
    event: NativeCalendarEventReadResponse.Event? = nil,
    reason: NativeCalendarEventReadResponse.Result.Reason? = nil
  ) -> NativeCalendarEventReadResponse {
    .init(commandContract: commandContract, result: .init(id: id,
      sourceVersion: version, status: status, event: event, reason: reason))
  }
}
