import Foundation
import HanlinPresentationKit
import HanlinRichUI
import LorvexCore

/// Only identity, persistence and canonical Lorvex actions live here. Document
/// authoring, interpretation, controls and rendering remain in the original SDK.
public enum LorvexRichDocumentAdapter {
  public static let appID = "lorvex"

  public static func identity(
    taskID: String, reminderID: String? = nil
  ) throws -> PresentationMessageIdentity {
    guard let task = UUID(uuidString: taskID),
      let document = UUID(uuidString: reminderID ?? taskID) else {
      throw LorvexRichContentError.invalidIdentity
    }
    return .init(appID: appID, conversationID: task, messageID: document)
  }

  public static func document(
    taskID: String, reminderID: String? = nil, storedJSON: String?, legacyText: String = ""
  ) throws -> HanlinRichDocument {
    let identity = try identity(taskID: taskID, reminderID: reminderID)
    if let storedJSON {
      let stored = try HanlinRichDocument.decodeJSON(storedJSON)
      // Duplication/recurrence copies content. Only the original SDK rebinds it.
      let document = stored.identity == identity ? stored : try stored.reidentified(to: identity)
      try document.validate(expectedIdentity: identity)
      return document
    }
    return try OpenUICatalogs.richDocument(
      appID: appID, containerID: identity.conversationID, documentID: identity.messageID,
      source: legacyText, plainText: legacyText,
      capabilities: ["lorvex.task.actions", "lorvex.reminder.actions"])
  }

  /// AI supplies source/fallback, never a trusted identity/profile/snapshot.
  /// Existing component values survive an edit with stable component IDs.
  public static func setSource(
    core: any LorvexCoreServicing, taskID: String, reminderID: String? = nil,
    source: String?, plainText: String?, clear: Bool = false, resetState: Bool = false
  ) async throws -> LorvexTask {
    guard clear ? (source == nil && plainText == nil && !resetState) : (source != nil && plainText != nil) else {
      throw LorvexRichContentError.invalidRequest
    }
    let task = try await core.loadTask(id: taskID)
    let previous: String?
    if let reminderID {
      guard let reminder = task.reminders.first(where: { $0.id == reminderID }) else {
        throw LorvexRichContentError.invalidIdentity
      }
      previous = reminder.richContent
    } else {
      previous = task.richContent
    }
    let encoded: String?
    if clear {
      encoded = nil
    } else {
      var content = try document(
        taskID: taskID, reminderID: reminderID, storedJSON: previous,
        legacyText: reminderID == nil ? task.notes : "")
      if resetState {
        // Decode/validate the existing document first. Reset is explicit user
        // intent, never an escape hatch for unknown versions or another app.
        content = try document(
          taskID: taskID, reminderID: reminderID, storedJSON: nil,
          legacyText: reminderID == nil ? task.notes : "")
      }
      content.source = source ?? ""
      content.plainText = plainText ?? ""
      encoded = try content.encodedJSON()
    }
    return try await save(
      core: core, taskID: taskID, reminderID: reminderID, encodedJSON: encoded)
  }

  public static func save(
    core: any LorvexCoreServicing, taskID: String, reminderID: String? = nil,
    encodedJSON: String?
  ) async throws -> LorvexTask {
    let normalizedJSON: String?
    if let encodedJSON {
      let document = try HanlinRichDocument.decodeJSON(
        encodedJSON, expectedIdentity: identity(taskID: taskID, reminderID: reminderID))
      normalizedJSON = try document.updatingSnapshot(document.snapshot).encodedJSON()
    } else {
      normalizedJSON = nil
    }
    if let reminderID {
      guard let rich = core as? any LorvexRichContentServicing else {
        throw LorvexRichContentError.unavailable
      }
      return try await rich.setTaskReminderRichContent(
        taskID: taskID, reminderID: reminderID, richContent: normalizedJSON)
    }
    return try await core.setTaskRichContent(taskID: taskID, richContent: normalizedJSON)
  }

  public static func actions(reminderID: String?) -> [HanlinRichDocumentAction] {
    var result: [HanlinRichDocumentAction] = [
      .init(id: "complete_task", title: copy("Complete task")),
      .init(id: "reopen_task", title: copy("Reopen task")),
      .init(id: "start_task", title: copy("Start task")),
      .init(id: "pause_task", title: copy("Pause task")),
      .init(id: "priority_high", title: copy("Set high priority")),
      .init(id: "priority_normal", title: copy("Set normal priority")),
      .init(id: "priority_low", title: copy("Set low priority")),
    ]
    if reminderID != nil {
      result += [
        .init(id: "reminder_later_15", title: copy("Remind me in 15 minutes")),
        .init(id: "cancel_reminder", title: copy("Cancel reminder")),
      ]
    }
    return result
  }

  public static func actionID(
    _ action: PresentationAction, taskID: String, reminderID: String?
  ) throws -> String {
    guard action.identity == (try identity(taskID: taskID, reminderID: reminderID)),
      let name = action.richDocumentActionID,
      actions(reminderID: reminderID).contains(where: { $0.id == name }) else {
      throw LorvexRichContentError.invalidAction
    }
    return name
  }

  /// The upstream form/table runtime emits a local completion event after its
  /// bound state changes. It carries no authority to mutate a Lorvex record.
  public static func isLocalContentAction(_ action: PresentationAction) -> Bool {
    guard action.name == "action",
      let event = action.parameters["event"]?.object,
      event["type"]?.string == "continue_conversation",
      event["params"]?.object?.isEmpty == true,
      event["humanFriendlyMessage"]?.string == "Save Changes",
      let formName = event["formName"]?.string, !formName.isEmpty else { return false }
    return action.richDocumentActionID == nil && action.richDocumentURL == nil
  }

  public static func acknowledgeDraftAction(
    _ action: PresentationAction, document: HanlinRichDocument
  ) throws -> PresentationValue {
    guard action.identity == document.identity,
      document.parts.contains(where: { $0.id == action.partID }) else {
      throw LorvexRichContentError.invalidAction
    }
    guard isLocalContentAction(action) else { throw LorvexRichContentError.saveFirst }
    return .bool(true)
  }

  public static func performCanonical(
    _ actionID: String, core: any LorvexCoreServicing, taskID: String, reminderID: String?
  ) async throws -> LorvexTask {
    guard actions(reminderID: reminderID).contains(where: { $0.id == actionID }) else {
      throw LorvexRichContentError.invalidAction
    }
    switch actionID {
    case "complete_task": return try await core.completeTaskReturningTask(id: taskID)
    case "reopen_task": return try await core.reopenTaskReturningTask(id: taskID)
    case "start_task": return try await core.startTaskReturningTask(id: taskID)
    case "pause_task": return try await core.pauseTaskReturningTask(id: taskID)
    case "priority_high": return try await core.updateTask(.init(id: taskID, priority: .p1))
    case "priority_normal": return try await core.updateTask(.init(id: taskID, priority: .p2))
    case "priority_low": return try await core.updateTask(.init(id: taskID, priority: .p3))
    case "cancel_reminder":
      guard let reminderID else { throw LorvexRichContentError.invalidIdentity }
      return try await core.removeTaskReminder(taskID: taskID, reminderID: reminderID)
    case "reminder_later_15":
      guard let reminderID, let rich = core as? any LorvexRichContentServicing else {
        throw LorvexRichContentError.unavailable
      }
      let when = LorvexDateFormatters.iso8601.string(from: Date().addingTimeInterval(15 * 60))
      return try await rich.rescheduleTaskReminder(
        taskID: taskID, reminderID: reminderID, reminderAt: when)
    default: throw LorvexRichContentError.invalidAction
    }
  }

  public static func catalogJSON() throws -> String {
    let id = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    let document = try OpenUICatalogs.richDocument(appID: appID, containerID: id, documentID: id)
    let value: [String: Any] = [
      "schema_version": 1,
      "instructions": OpenUICatalogs.instructions(for: document.snapshot.profile),
      "source_max_utf8_bytes": HanlinRichDocument.maximumSourceBytes,
      "state_max_utf8_bytes": HanlinRichDocument.maximumStateBytes,
      "document_max_utf8_bytes": HanlinRichDocument.maximumDocumentBytes,
      "rich_content_max_escaped_bytes": 120_000,
      "task_text_combined_max_escaped_bytes": 200_000,
      "document_actions": actions(reminderID: "catalog-only").map { ["id": $0.id, "title": $0.title] },
      "authoring": "Call set_rich_content with id, optional reminder_id, source and plain_text. Supply reset_state:true to intentionally reset saved form values; otherwise values are preserved. Supply clear:true alone to remove rich content. Legacy notes are retained. Never provide a snapshot or profile. Buttons may use @ToAssistant context {hanlinDocumentAction: action ID}; they always act on the containing task/reminder."
    ]
    return String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
                  as: UTF8.self)
  }
}

public enum LorvexRichContentError: Error, LocalizedError {
  case invalidIdentity, unavailable, invalidRequest, invalidAction, saveFailed, saveFirst
  public var errorDescription: String? {
    switch self {
    case .invalidIdentity: copy("This content belongs to another task or reminder.")
    case .unavailable: copy("Rich content editing is unavailable in this view.")
    case .invalidRequest: copy("Provide source and plain_text, or clear:true without content.")
    case .invalidAction: copy("This action is unavailable for this task or reminder.")
    case .saveFailed: copy("Could not save. Your changes are still here; try again.")
    case .saveFirst: copy("Save the content before using its task actions.")
    }
  }
}

private final class RichContentBundleMarker: NSObject {}
let richContentBundle: Bundle = {
  #if SWIFT_PACKAGE
  return .module
  #else
  return Bundle(for: RichContentBundleMarker.self)
  #endif
}()
func copy(_ key: String) -> String {
  richContentBundle.localizedString(forKey: key, value: key, table: "Localizable")
}
