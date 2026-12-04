import GRDB
import LorvexDomain
import LorvexSync

/// Adapt the existing process protocol to the app's shared original habit command.
enum NativeHabitOperations {
  static let commandContract = "habit_completion_v1"
  static let actions = ["complete_habit", "uncomplete_habit"]

  static func command(for request: NativeRequest) throws -> HabitCompletionCommand {
    guard request.commandContract == commandContract else {
      throw NativeError.invalidRequest("unsupported habit command contract")
    }
    let action: HabitCompletionCommand.Action
    switch request.action {
    case "complete_habit": action = .complete
    case "uncomplete_habit": action = .uncomplete
    default: throw NativeError.invalidRequest("unsupported habit action")
    }
    let habitId = try EntityID.parseIDWithSentinel(
      request.arguments.id, field: "habit_id", sentinel: nil).get()
    guard let date = request.arguments.date else {
      throw NativeError.invalidRequest("habit date is required")
    }
    return try HabitCompletionCommand(action: action, habitId: habitId, date: date)
  }

  static func apply(
    _ db: Database, command: HabitCompletionCommand, session: HlcSession,
    deviceId: String, now: String
  ) throws -> Bool {
    try command.execute(db, hlc: session, deviceId: deviceId, timestamp: { now }).changed
  }
}
