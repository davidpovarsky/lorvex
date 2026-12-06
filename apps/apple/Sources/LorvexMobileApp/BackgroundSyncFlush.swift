import Foundation
import LorvexCore
import LorvexMobile

#if canImport(UIKit)
  /// Take the shared database background task before yielding to the main actor.
  /// Its expiration handler releases SQLite locks even if CloudKit is still waiting.
  @MainActor
  enum BackgroundSyncFlush {
    @discardableResult
    static func flushThenSuspend(
      store: MobileStore, cloudAccount: LorvexCloudAccountState? = nil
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
        await store.flushCloudSyncBeforeSuspension()
      }
      BackgroundDatabaseWork.registerExpirationHandler(ownerID) { worker.cancel() }
      return worker
    }
  }
#endif
