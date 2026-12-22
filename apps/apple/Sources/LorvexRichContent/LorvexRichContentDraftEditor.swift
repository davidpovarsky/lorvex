import SwiftUI
import LorvexCore
import HanlinChatUI
import HanlinPresentationKit

/// The original document editor inside an existing task edit transaction.
/// Values stay in the parent draft until that form's Save succeeds.
@MainActor
public struct LorvexRichContentDraftEditor: View {
  private let taskID: String
  private let legacyText: String
  private let controller: HanlinRichDocumentController
  @Binding private var storedJSON: String?
  @Binding private var isValid: Bool
  @State private var document: HanlinRichDocument?
  @State private var error: String?

  public init(
    taskID: String, legacyText: String, storedJSON: Binding<String?>,
    isValid: Binding<Bool>, controller: HanlinRichDocumentController
  ) {
    self.taskID = taskID
    self.legacyText = legacyText
    self.controller = controller
    _storedJSON = storedJSON
    _isValid = isValid
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: LorvexDesign.Spacing.m) {
      if let current = document {
        HanlinRichDocumentEditor(
          document: Binding(get: { document ?? current }, set: changed),
          controller: controller,
          actions: LorvexRichDocumentAdapter.actions(reminderID: nil),
          perform: { action in
            try LorvexRichDocumentAdapter.acknowledgeDraftAction(action, document: document ?? current)
          })
      } else if storedJSON == nil {
        Button {
          do {
            changed(
              try LorvexRichDocumentAdapter.document(
                taskID: taskID, storedJSON: nil, legacyText: legacyText))
          } catch { self.error = error.localizedDescription }
        } label: {
          Label(copy("Add rich content"), systemImage: "doc.richtext")
        }
        .accessibilityIdentifier("task.edit.addRichContent")
      } else {
        // An unsupported future document stays byte-exact. Other fields of the
        // task may still be edited without forcing a content conversion.
        Text(copy("Task content")).font(.headline)
      }
      if let error {
        Text(error).font(.callout).foregroundStyle(.red)
          .accessibilityIdentifier("task.edit.richContent.error")
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("task.edit.richContent")
    .onAppear {
      guard document == nil, storedJSON != nil else { return }
      do {
        document = try LorvexRichDocumentAdapter.document(
          taskID: taskID, storedJSON: storedJSON, legacyText: legacyText)
      } catch { self.error = error.localizedDescription }
    }
  }

  private func changed(_ next: HanlinRichDocument) {
    // Keep an invalid/oversized edit visible, and block the form's Save until
    // it is fixed. The last serialized value must never masquerade as the edit.
    document = next
    do {
      storedJSON = try next.encodedJSON()
      isValid = true
      error = nil
    } catch {
      isValid = false
      self.error = error.localizedDescription
    }
  }
}
