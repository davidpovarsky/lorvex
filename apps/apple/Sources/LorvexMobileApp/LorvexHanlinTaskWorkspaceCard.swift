#if canImport(UIKit)
  import LorvexHanlinAgent
  import LorvexMobile
  import SwiftUI
  import LorvexCore

  @MainActor
  struct LorvexHanlinTaskWorkspaceCard: View {
    let request: LorvexHanlinTaskWorkspace
    let store: MobileStore
    let transcriptHeight: CGFloat
    let expand: () -> Void

    var body: some View {
      VStack(spacing: 0) {
        HStack {
          Label(String(localized: "Live task workspace"), systemImage: "point.3.connected.trianglepath.dotted")
            .font(.headline)
          Spacer()
          Button(action: expand) {
            Label(String(localized: "Expand workspace"), systemImage: "arrow.up.left.and.arrow.down.right")
              .labelStyle(.iconOnly)
              .frame(width: 44, height: 44)
              .contentShape(Rectangle())
          }
          .accessibilityIdentifier("hanlin.workspace.expand")
        }
        .padding(LorvexDesign.Spacing.m)
        MobileTaskWorkspaceView(
          store: store, presentationName: request.presentation, rootTaskID: request.rootTaskID,
          listID: request.listID, embedded: true)
      }
      .frame(height: min(648, max(0, transcriptHeight - 16)))
      .background(.background, in: RoundedRectangle(cornerRadius: 18))
      .overlay { RoundedRectangle(cornerRadius: 18).stroke(.quaternary) }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("hanlin.workspace." + request.id)
    }
  }
#endif
