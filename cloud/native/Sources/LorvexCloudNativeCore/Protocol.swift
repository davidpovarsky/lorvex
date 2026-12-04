import Foundation
import LorvexDomain
import LorvexSync

public struct NativeRequest: Codable, Sendable {
  public let envelopes: [SyncEnvelope]
  public let action: String
  public let arguments: Arguments
  public let deviceId: String
  public let now: String?
  public let timezone: String?
  public let snapshotScope: String?
  public let observedVersions: [String]?
  public let commandContract: String?

  public struct Arguments: Codable, Sendable {
    public let id: String
    public let dependsOnId: String?
    public let date: String?
    public init(id: String, dependsOnId: String? = nil, date: String? = nil) {
      self.id = id
      self.dependsOnId = dependsOnId
      self.date = date
    }
    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      id = try container.decode(String.self, forKey: .id)
      dependsOnId = try container.decodeIfPresent(String.self, forKey: .dependsOnId)
      // This additive field was unknown to original task requests. Keep their
      // decode behavior; the habit entry separately requires a valid date.
      date = try? container.decodeIfPresent(String.self, forKey: .date)
    }
    enum CodingKeys: String, CodingKey {
      case id, date
      case dependsOnId = "depends_on_id"
    }
  }

  enum CodingKeys: String, CodingKey {
    case envelopes, action, arguments, now, timezone
    case deviceId = "device_id"
    case snapshotScope = "snapshot_scope"
    case observedVersions = "observed_versions"
    case commandContract = "command_contract"
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    envelopes = try container.decode([SyncEnvelope].self, forKey: .envelopes)
    action = try container.decode(String.self, forKey: .action)
    arguments = try container.decode(Arguments.self, forKey: .arguments)
    deviceId = try container.decode(String.self, forKey: .deviceId)
    now = try container.decodeIfPresent(String.self, forKey: .now)
    timezone = try container.decodeIfPresent(String.self, forKey: .timezone)
    snapshotScope = try container.decodeIfPresent(String.self, forKey: .snapshotScope)
    observedVersions = try container.decodeIfPresent([String].self, forKey: .observedVersions)
    // Preserve the original task decoder's tolerance of an unknown key. Habit
    // execution still requires the exact acknowledged String contract.
    commandContract = try? container.decodeIfPresent(String.self, forKey: .commandContract)
  }

  public init(envelopes: [SyncEnvelope], action: String, arguments: Arguments,
    deviceId: String = "lorvex-cloud-server", now: String? = nil, timezone: String? = nil,
    snapshotScope: String? = nil, observedVersions: [String]? = nil,
    commandContract: String? = nil) {
    self.envelopes = envelopes
    self.action = action
    self.arguments = arguments
    self.deviceId = deviceId
    self.now = now
    self.timezone = timezone
    self.snapshotScope = snapshotScope
    self.observedVersions = observedVersions
    self.commandContract = commandContract
  }
}

public struct NativeResponse: Codable, Sendable {
  public let envelopes: [SyncEnvelope]
  public let result: Result
  public let changed: Bool
  public let snapshotScope: String?

  enum CodingKeys: String, CodingKey {
    case envelopes, result, changed
    case snapshotScope = "snapshot_scope"
  }

  public struct Result: Codable, Sendable {
    public let task: JSONValue
    init(task: JSONValue) { self.task = task }
    enum CodingKeys: String, CodingKey { case task }
    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      task = try container.decode(ProcessJSON.self, forKey: .task).value
    }
    public func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(ProcessJSON(task), forKey: .task)
    }
  }
}

public enum NativeError: Error, CustomStringConvertible {
  case invalidRequest(String)
  case incompleteSnapshot(String)
  case missingResource(String)

  public var description: String {
    switch self {
    case .invalidRequest(let message): return "invalid_request: " + message
    case .incompleteSnapshot(let message): return "incomplete_snapshot: " + message
    case .missingResource(let name): return "missing_resource: " + name
    }
  }
}


// Narrow process-wire bridge; the canonical JSONValue remains unchanged.
private struct ProcessJSON: Codable {
  let value: JSONValue
  init(_ value: JSONValue) { self.value = value }

  init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() { value = .null }
    else if let decoded = try? container.decode(Bool.self) { value = .bool(decoded) }
    else if let decoded = try? container.decode(Int64.self) { value = .int(decoded) }
    else if let decoded = try? container.decode(UInt64.self) { value = .uint(decoded) }
    else if let decoded = try? container.decode(Double.self) { value = .double(decoded) }
    else if let decoded = try? container.decode(String.self) { value = .string(decoded) }
    else if let decoded = try? container.decode([ProcessJSON].self) {
      value = .array(decoded.map(\.value))
    } else {
      value = .object(try container.decode([String: ProcessJSON].self).mapValues(\.value))
    }
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch value {
    case .null: try container.encodeNil()
    case .bool(let value): try container.encode(value)
    case .int(let value): try container.encode(value)
    case .uint(let value): try container.encode(value)
    case .double(let value): try container.encode(value)
    case .string(let value): try container.encode(value)
    case .array(let values): try container.encode(values.map(ProcessJSON.init))
    case .object(let values): try container.encode(values.mapValues(ProcessJSON.init))
    }
  }
}
