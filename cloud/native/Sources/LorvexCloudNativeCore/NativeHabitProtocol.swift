import Foundation
import LorvexSync

/// Internal process response. The public MCP response remains the raw habit catalog.
public struct NativeHabitResponse: Codable, Sendable {
  public let commandContract: String
  public let envelopes: [SyncEnvelope]
  public let result: Result
  public let changed: Bool
  public let snapshotScope: String?

  enum CodingKeys: String, CodingKey {
    case envelopes, result, changed
    case commandContract = "command_contract"
    case snapshotScope = "snapshot_scope"
  }

  public struct Result: Codable, Sendable {
    /// The canonical identity actually executed, never an echo of unparsed input.
    public let habitId: String
    public let date: String

    enum CodingKeys: String, CodingKey {
      case date
      case habitId = "habit_id"
    }
  }
}
