import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync

/// An additive read contract. The response cannot carry a mutation or a clock.
public struct NativeDailyBriefingReadResponse: Codable, Sendable, Equatable {
  public let commandContract: String
  public let result: Result

  public struct Result: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable, Equatable {
      case materialized, absent, deferred, refused
    }
    public enum Reason: String, Codable, Sendable, Equatable {
      case schemaTooNew = "schema_too_new"
      case operationallyUnusableHlc = "operationally_unusable_hlc"
      case invalidEnvelope = "invalid_envelope"
      case invalidPayload = "invalid_payload"
    }
    public let date: String
    public let status: Status
    public let briefing: String?
    public let reason: Reason?

    enum CodingKeys: String, CodingKey { case date, status, briefing, reason }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(date, forKey: .date)
      try container.encode(status, forKey: .status)
      if let briefing { try container.encode(briefing, forKey: .briefing) }
      else { try container.encodeNil(forKey: .briefing) }
      if let reason { try container.encode(reason, forKey: .reason) }
      else { try container.encodeNil(forKey: .reason) }
    }
  }

  enum CodingKeys: String, CodingKey {
    case commandContract = "command_contract"
    case result
  }
}

/// First-materialize one captured account/day envelope with the original engine.
/// Bootstrap, tombstones and future-field shadows live only in this invocation.
public enum NativeDailyBriefingRead {
  public static let action = "read_daily_briefing"
  public static let commandContract = "daily_briefing_read_v1"

  public static func execute(_ request: NativeRequest) throws -> NativeDailyBriefingReadResponse {
    guard request.action == action, request.commandContract == commandContract,
      !request.deviceId.isEmpty,
      request.deviceId.utf8.count <= SyncEnvelope.maxEnvelopeDeviceIdLen,
      request.envelopes.count <= 1,
      request.snapshotScope == nil, request.observedVersions == nil,
      request.now == nil, request.timezone == nil,
      request.arguments.dependsOnId == nil, request.arguments.date == nil
    else { throw NativeError.invalidRequest("invalid daily briefing read contract") }
    guard let parsed = IsoDate.parse(request.arguments.id),
      parsed.canonicalString == request.arguments.id
    else { throw NativeError.invalidRequest("daily briefing date must be canonical") }
    let date = parsed.canonicalString
    guard let envelope = request.envelopes.first else {
      return response(date: date, status: .absent)
    }
    guard envelope.entityType == .dailyBriefing, envelope.entityId == date else {
      throw NativeError.invalidRequest("daily briefing identity does not match the requested day")
    }
    if case .failure = envelope.validate() {
      return response(date: date, status: .refused, reason: .invalidEnvelope)
    }
    let store = try Bootstrap.store()
    return try materialize(envelope, in: store)
  }

  /// This package-local seam shares the actual writer boundary with fault tests.
  /// Production calls it only after the narrow request/envelope fences above.
  package static func materialize(
    _ envelope: SyncEnvelope, in store: LorvexStore
  ) throws -> NativeDailyBriefingReadResponse {
    let date = envelope.entityId
    do {
      return try store.writer.write { db in
        let registry = EntityApplierRegistry(
          appliers: EntityApplierRegistry.defaultEntityAppliers())
        let outcome = try Apply.applyEnvelope(db, registry: registry, envelope: envelope)
        switch outcome {
        case .applied:
          break
        case .skipped:
          guard envelope.operation == .delete else {
            throw NativeError.incompleteSnapshot("daily briefing upsert was unexpectedly skipped")
          }
        case .deferred(let reason):
          switch reason {
          case .schemaTooNew:
            return response(date: date, status: .deferred, reason: .schemaTooNew)
          case .operationallyUnusableHlc:
            return response(date: date, status: .deferred, reason: .operationallyUnusableHlc)
          default:
            throw NativeError.incompleteSnapshot("daily briefing has an unexpected dependency")
          }
        case .repairRequired, .remapped:
          throw NativeError.incompleteSnapshot("daily briefing read cannot perform a repair or remap")
        }
        let stored = try DailyBriefingRepo.briefing(db, date: date)
        if envelope.operation == .delete {
          guard stored == nil else {
            throw NativeError.incompleteSnapshot("daily briefing delete left a live row")
          }
          return response(date: date, status: .absent)
        }
        // Same Foundation operation as the original app's trimmedNilIfEmpty.
        guard let text = stored?.trimmingCharacters(in: .whitespacesAndNewlines),
          !text.isEmpty else {
          throw NativeError.incompleteSnapshot("daily briefing apply did not materialize text")
        }
        return response(date: date, status: .materialized, briefing: text)
      }
    } catch ApplyError.invalidPayload(_) {
      // Original payload refusal is the only Apply error that selects compatibility null.
      // Resource, schema-manifest, SQLite and all other errors still propagate.
      return response(date: date, status: .refused, reason: .invalidPayload)
    }
  }

  private static func response(
    date: String, status: NativeDailyBriefingReadResponse.Result.Status,
    briefing: String? = nil, reason: NativeDailyBriefingReadResponse.Result.Reason? = nil
  ) -> NativeDailyBriefingReadResponse {
    NativeDailyBriefingReadResponse(commandContract: commandContract,
      result: .init(date: date, status: status, briefing: briefing, reason: reason))
  }
}
