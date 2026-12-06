import SwiftUI
import LorvexMobile

/// Domain UI reads the same Store as chat tools and task navigation. Historical
/// get_summary tool payloads remain in the original Hanlin activity history.
@MainActor
struct LorvexHanlinDashboard: View {
    let store: MobileStore

    var body: some View {
        MobileStoreTaskOverviewView(store: store)
    }
}
