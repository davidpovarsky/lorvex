#if canImport(UIKit)
import LorvexHanlinAgent
import LorvexMobile
import SwiftUI

@MainActor
struct LorvexHanlinTaskWorkspaceCard: View {
  let request: LorvexHanlinTaskWorkspace
  let store: MobileStore
  let expand: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Label(String(localized: "Live task workspace"), systemImage: "point.3.connected.trianglepath.dotted")
          .font(.headline)
        Spacer()
        Button(String(localized: "Expand workspace"), systemImage: "arrow.up.left.and.arrow.down.right",
          action: expand)
        .labelStyle(.iconOnly)
        .accessibilityIdentifier("hanlin.workspace.expand")
      }
      .padding(12)
      MobileTaskWorkspaceView(
        store: store, presentationName: request.presentation, rootTaskID: request.rootTaskID,
        listID: request.listID, embedded: true)
        .frame(height: 580)
    }
    .background(.background, in: RoundedRectangle(cornerRadius: 18))
    .overlay { RoundedRectangle(cornerRadius: 18).stroke(.quaternary) }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("hanlin.workspace." + request.id)
  }
}
#endif
