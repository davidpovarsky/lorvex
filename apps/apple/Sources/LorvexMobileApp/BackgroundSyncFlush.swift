import Foundation
import LorvexCore
import LorvexMobile

#if canImport(UIKit)
  import UIKit

  /// Take the shared database background task before yielding to the main actor.
  /// Its expiration handler releases SQLite locks even if CloudKit is still waiting.
  @MainActor
  enum BackgroundSyncFlush {
    @discardableResult
    static func flushThenSuspend(
      store: MobileStore, delegate: LorvexMobileAppDelegate,
      cloudAccount: LorvexCloudAccountState? = nil
    ) -> Task<Void, Never>? {
      BackgroundDatabaseWork.begin()
      let ownerID = UUID()
      let worker = Task { @MainActor in
        defer {
          BackgroundDatabaseWork.unregisterExpirationHandler(ownerID)
          BackgroundDatabaseWork.end()
        }
        guard !DatabaseSuspension.isSuspended, !Task.isCancelled else { return }
        await store.flushAutosaveDraftsBeforeSuspension()
        guard !DatabaseSuspension.isSuspended, !Task.isCancelled else { return }
        // Preserve the existing iTorah Cloud flush within upstream's one
        // shared database background-task lifetime.
        await cloudAccount?.flushBeforeSuspension()
        guard !DatabaseSuspension.isSuspended, !Task.isCancelled else { return }
        #if DEBUG && targetEnvironment(simulator)
          if let hint = await store.deliverPreviewSuggestion() {
            // simctl push rejects content-available without a visible
            // alert. Exercise the delegate entry point with a test hint.
            await withCheckedContinuation { (finished: CheckedContinuation<Void, Never>) in
              delegate.application(UIApplication.shared, didReceiveRemoteNotification: hint) { _ in
                finished.resume()
              }
            }
          }
        #endif
        guard !DatabaseSuspension.isSuspended, !Task.isCancelled else { return }
        await store.flushCloudSyncBeforeSuspension()
      }
      BackgroundDatabaseWork.registerExpirationHandler(ownerID) { worker.cancel() }
      return worker
    }
  }
#endif
