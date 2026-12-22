import Foundation
import MCP
import LorvexRichContent

extension ToolRegistry {
  func richContentCatalogResult(arguments: [String: Value]) async throws -> CallTool.Result {
    .init(
      content: [.text(text: try LorvexRichDocumentAdapter.catalogJSON(), annotations: nil, _meta: nil)], isError: false)
  }

  func setRichContentResult(arguments: [String: Value]) async throws -> CallTool.Result {
    guard let id = arguments["id"]?.stringValue, !id.isEmpty else {
      return Self.errorResult(code: "validation", message: "A task id is required.", toolName: "set_rich_content")
    }
    let value = try await coreBridge.setRichContent(
      taskID: id, reminderID: arguments["reminder_id"]?.stringValue,
      source: arguments["source"]?.stringValue, plainText: arguments["plain_text"]?.stringValue,
      clear: arguments["clear"]?.boolValue ?? false,
      resetState: arguments["reset_state"]?.boolValue ?? false)
    return successResult(text: "Saved rich content.", value: value)
  }
}

extension CoreBridgeClient {
  func setRichContent(
    taskID: String, reminderID: String?, source: String?, plainText: String?, clear: Bool, resetState: Bool
  ) async throws -> Value {
    Self.taskValue(
      from: try await LorvexRichDocumentAdapter.setSource(
        core: service, taskID: taskID, reminderID: reminderID,
        source: source, plainText: plainText, clear: clear, resetState: resetState))
  }
}
