import Foundation
import LorvexCore
import LorvexMobile
import LorvexSystemIntents
import LorvexHanlinAgent
import SwiftUI
import UserNotifications
#if os(iOS)
import HanlinChatPresentation
#endif

@main
struct LorvexMobileApp: App {
  #if canImport(UIKit)
    @UIApplicationDelegateAdaptor(LorvexMobileAppDelegate.self) private var appDelegate
  #endif
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass

  @State private var store: MobileStore
  @State private var remoteBridge: LorvexRemoteBridgeState
  @State private var cloudAccount: LorvexCloudAccountState?
  @State private var chatGPTAccount: LorvexChatGPTAccountState
  @State private var hanlinAssistant: LorvexHanlinAssistantState
  @State private var hanlinPanel = LorvexHanlinPanelState()
  #if os(iOS)
  @State private var hanlinPresentation = HanlinChatPresentationController()
  @AppStorage("lorvex.hanlin.launcherStyle") private var hanlinLauncherStyle = HanlinLauncherStyle.floatingCapsule.rawValue
  #endif

  // Retained for the process lifetime and activated during App initialization,
  // before any SwiftUI view task runs. A WatchConnectivity background launch
  // must not depend on the root view being constructed before its delegate is
  // ready.
  #if canImport(WatchConnectivity)
    private let watchReceiver: PhoneWatchConnectivityReceiver?
  #endif

  init() {
    #if canImport(UIKit)
      // The system runs App Intents in this process while it is in the
      // background, where the store's connections may still be suspended from
      // the app's last trip there. Each intent takes the store back through
      // this before it uses it.
      DatabaseSuspension.installBackgroundAccess(BackgroundDatabaseWork.access)
    #endif
    // App Intents can write the shared store without going through
    // `MobileStore`. Route those committed writes through the same coalesced
    // invalidation observed by the open UI, and relay widget/MCP Darwin signals.
    DatabaseChangeSignal.configureApplicationProcess()
    let builtStore = Self.makeStore()
    builtStore.diagnosticFallback = .live
    _store = State(initialValue: builtStore)
    _remoteBridge = State(initialValue: LorvexRemoteBridgeState(
      core: builtStore.assistantCore,
      didWrite: { [weak builtStore] in _ = await builtStore?.refresh() }))
    let cloud = (builtStore.assistantCore as? any CloudSyncEngineStore).map {
      LorvexCloudAccountState(
        core: $0,
        disableICloud: { [weak builtStore] in
          await builtStore?.setCloudSyncModeFromSettings(.off)
        },
        didChangeAccount: { [weak builtStore] accountID in
          builtStore?.taskWorkspacePreferences.accountDidChange(accountID)
        },
        didSync: { [weak builtStore] in
          _ = await builtStore?.refresh()
        })
    }
    builtStore.taskWorkspacePreferences.followAccount { [weak cloud] in cloud?.accountID }
    _cloudAccount = State(initialValue: cloud)
    _chatGPTAccount = State(initialValue: LorvexChatGPTAccountState())
    _hanlinAssistant = State(initialValue: LorvexHanlinAssistantState(
      core: builtStore.assistantCore,
      didWrite: { [weak builtStore] in _ = await builtStore?.refresh() }))
    #if canImport(UIKit)
      // A silent push can launch the app in the background, where no scene
      // connects and the root view's task that attaches the store never runs.
      LorvexMobileAppDelegate.launchStore = builtStore
    #endif
    // The root view starts these too, but a background launch never builds it.
    // A reminder's button or a Shortcuts action handled there changes the
    // database, and it is the store's observers that then re-plan the
    // reminders, the badge, and the widgets.
    builtStore.startLifetimeObserversIfNeeded()

    #if canImport(WatchConnectivity)
      let receiver = PhoneWatchConnectivityReceiver(
        store: builtStore,
        databaseAccess: PhoneWatchDatabaseAccess(
          begin: { BackgroundDatabaseWork.begin() },
          end: { BackgroundDatabaseWork.end() }))
      receiver?.activate()
      watchReceiver = receiver
    #endif
  }

  @MainActor
  private static func makeStore() -> MobileStore {
    MobileStoreFactory(
      feedbackProviderFactory: {
        #if canImport(UIKit)
          return UIKitFeedbackProvider()
        #else
          return NoOpFeedbackProvider()
        #endif
      },
      taskReminderSchedulerFactory: {
        UserNotificationTaskReminderScheduler(
          fallbackBody: MobileTaskReminderStrings.fallbackBody,
          actionTitles: MobileTaskReminderStrings.actionTitles)
      },
      habitReminderSchedulerFactory: {
        UserNotificationHabitReminderScheduler(body: MobileHabitReminderStrings.body)
      },
      setBadge: BadgeCoordinator.liveBadgeSetter,
      notificationAuthorizationStatusProvider: {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
      }
    ).makeStore()
  }

  #if os(iOS)
  private var launcherStyle: HanlinLauncherStyle {
    HanlinLauncherStyle(rawValue: hanlinLauncherStyle) ?? .floatingCapsule
  }
  private var hanlinLabels: HanlinLauncherLabels {
    .init(title: "Hanlin", ask: String(localized: "Ask Hanlin"),
          placeholder: String(localized: "Ask Hanlin…"), send: String(localized: "Send"),
          close: String(localized: "Close"), sheet: String(localized: "Open in sheet"),
          inspector: String(localized: "Open in inspector"))
  }
  private var hanlinLauncher: some View {
    HanlinLauncher(style: launcherStyle, controller: hanlinPresentation,
      draft: Binding(get: { hanlinPanel.quickDraft }, set: { hanlinPanel.quickDraft = $0 }),
      labels: hanlinLabels, onQuickSubmit: { text in
        let provider = UserDefaults.standard.string(forKey: "lorvex.hanlin.provider") ?? "OpenRouter"
        let endpoint = UserDefaults.standard.string(forKey: "lorvex.hanlin.endpoint") ?? "https://openrouter.ai/api/v1"
        let scope = LorvexHanlinPanelState.quickScope(localAccountID: cloudAccount?.accountID,
          provider: provider, endpoint: endpoint,
          chatGPTAccountID: chatGPTAccount.canUsePlan ? chatGPTAccount.activeAccountID : nil)
        hanlinPanel.pendingQuickPrompt = .init(text: text, localAccountID: cloudAccount?.accountID,
          provider: provider, expectedScope: scope)
        hanlinPanel.quickDraft = ""
      })

  }
  #endif

  @ViewBuilder
  private var assistantRootContent: some View {
    #if os(iOS)
    LorvexMobileStoreRootView(store: store, assistantToolbar:
      launcherStyle == .toolbarCapsule ? { AnyView(hanlinLauncher) } : nil)
      .modifier(LorvexHanlinLauncherOverlay(
        usesOverlay: launcherStyle != .toolbarCapsule,
        launcherIsVisible: hanlinPresentation.showsLauncher,
        bottomClearance: horizontalSizeClass == .compact
          ? LorvexDesign.Spacing.hanlinLauncherCompactBottomClearance
          : LorvexDesign.Spacing.hanlinLauncherRegularBottomClearance,
        launcher: hanlinLauncher))
      .hanlinChatPresentation(controller: hanlinPresentation, labels: hanlinLabels) { _ in
        LorvexHanlinAssistantView(
          assistant: hanlinAssistant, store: store, remoteBridge: remoteBridge,
          cloudAccount: cloudAccount, chatGPTAccount: chatGPTAccount, panel: hanlinPanel)
      }
      .onChange(of: hanlinAssistant.messages.flatMap(\.workspaces).map(\.id)) { _, requests in
        if !requests.isEmpty, hanlinPresentation.isPresented, hanlinPresentation.mode == .sheet {
          // A real tool result needs room for its original interactive workspace.
          hanlinPresentation.detent = .large
        }
      }
      .onChange(of: hanlinPresentation.isPresented) { _, presented in
        if !presented {
          hanlinPanel.close()
          Task { await hanlinAssistant.cancel() }
        }
      }
      .onChange(of: cloudAccount?.accountID) { _, _ in
        hanlinPanel.pendingQuickPrompt = nil
        hanlinPanel.quickDraft = ""
        hanlinPanel.cancelPendingSend()
        hanlinPresentation.dismiss()
      }
    #else
    LorvexMobileStoreRootView(store: store)
    #endif
  }

  @ViewBuilder
  private var rootContent: some View {
    assistantRootContent
      .lorvexMobileSystemEntrypoints(store: store)
      .environment(\.lorvexTaskWorkspaceAccountID, cloudAccount?.accountID)
      .confirmationDialog(
        "Allow this change from ChatGPT?",
        isPresented: Binding(
          get: { remoteBridge.pendingApproval != nil },
          set: { if !$0 && remoteBridge.pendingApproval != nil {
            remoteBridge.resolveApproval(false)
          } }),
        titleVisibility: .visible
      ) {
        Button("Allow change") { remoteBridge.resolveApproval(true) }
        Button("Deny", role: .cancel) { remoteBridge.resolveApproval(false) }
      } message: {
        Text(remoteBridge.pendingApproval?.description ??
          "This request changes your local Lorvex data.")
      }
      .task {
        #if canImport(UIKit)
          appDelegate.store = store
          // A background notification action may have failed before this
          // attachment (no observer was live); surface the recorded breadcrumb
          // now instead of losing it.
          await store.consumePendingNotificationActionError()
        #endif
        #if DEBUG
          #if os(iOS)
            DebugLaunchOrientation.applyIfRequested()
          #endif
          // iOS 27 reports a foreground launch as backgrounded until its scene
          // connects, so the store starts suspended and resumes as the scene
          // turns active; seeding before that is refused write by write.
          var waits = 0
          while DatabaseSuspension.isSuspended, waits < 100 {
            try? await Task.sleep(for: .milliseconds(100))
            waits += 1
          }
          await store.debugSeedSampleDataIfNeeded()
          // Load the snapshot before resolving a launch deep-link so hooks that
          // read seeded data (e.g. `lorvex://firsttask`) see it rather than an
          // empty store.
          _ = await store.refresh()
          store.debugApplyLaunchNavigationIfNeeded()
          #if os(iOS)
            await DebugListScroller.scrollIfRequested()
            await DebugInteractionDriver.runIfRequested(store: store)
            await DebugAccessibilityDump.dumpIfRequested()
          #endif
        #endif
      }
  }

  var body: some Scene {
    WindowGroup(MobileAppMetadata.appDisplayName) {
      #if DEBUG
        if CommandLine.arguments.contains("-lorvexWidgetGallery") {
          WidgetGalleryHostView()
        } else {
          rootContent
        }
      #else
        rootContent
      #endif
    }
    .lorvexMobileCommands(store: store)
    .lorvexReminderBackgroundRefresh(store: store)
    .onChange(of: scenePhase, initial: true) { previousPhase, phase in
      if phase == .active {
        // Everything below reaches the database, which refuses locks while the
        // app is suspended. The scene can already be active when this observer
        // attaches, so its initial value must take the database back too.
        DatabaseSuspension.resume()
        remoteBridge.startPolling()
        cloudAccount?.startPolling()
        Task { await store.refreshOnActivation() }
      }
      if phase != .active {
        remoteBridge.stopPolling()
        cloudAccount?.stopPolling()
      }
      #if os(iOS)
        if previousPhase == .active, phase == .inactive {
          // Save the focused field as soon as editing is interrupted. iOS may
          // grant no additional execution time once the app is in the background.
          Task {
            guard !DatabaseSuspension.isSuspended else { return }
            await store.flushAutosaveDraftsBeforeSuspension()
          }
        }
        if phase == .background, previousPhase != .background {
          // Ask iOS for a periodic background wake to re-arm the rolling reminder
          // window while the app is suspended (see ``ReminderBackgroundRefresh``).
          ReminderBackgroundRefresh.schedule()
          // Send what this device queued, then give up the App Group
          // database's locks before the system suspends this process.
          BackgroundSyncFlush.flushThenSuspend(store: store, cloudAccount: cloudAccount)
        }
      #endif
    }
  }
}

private extension Scene {
  @SceneBuilder
  func lorvexMobileCommands(store: MobileStore) -> some Scene {
    #if os(iOS)
      self.commands {
        LorvexMobileAppCommands(store: store)
      }
    #else
      self
    #endif
  }

  /// Registers the reminder-window background-refresh handler. Best-effort: iOS
  /// decides when to run it, and foreground/push replenishment remain the primary
  /// paths (see ``ReminderBackgroundRefresh``).
  @SceneBuilder
  func lorvexReminderBackgroundRefresh(store: MobileStore) -> some Scene {
    #if os(iOS)
      self.backgroundTask(.appRefresh(ReminderBackgroundRefresh.taskIdentifier)) {
        // Queue the next wake up front so an early expiration still leaves a
        // future opportunity scheduled, then run the same reminder-window
        // replenishment the foreground refresh fan-out does.
        ReminderBackgroundRefresh.schedule()
        await BackgroundDatabaseWork.run {
          // Apply what other devices changed first, so a task completed
          // elsewhere does not get its reminder armed again here.
          guard !Task.isCancelled else { return }
          await store.syncInBackgroundWake()
          guard !Task.isCancelled else { return }
          await store.replenishReminderWindow()
          guard !Task.isCancelled else { return }
          await store.publishWidgetSnapshotInBackgroundWake()
        }
      }
    #else
      self
    #endif
  }
}

#if os(iOS)
  @MainActor
  private struct LorvexMobileAppCommands: Commands {
    let store: MobileStore

    var body: some Commands {
      CommandMenu(MobileCommandTitles.workspaceMenu) {
        Button(MobileCommandTitles.refresh) {
          Task { await store.refresh() }
        }
        .keyboardShortcut("r", modifiers: .command)

        Divider()

        // ⌘1–⌘4 follow the tab bar left to right, and Habits and Memory take
        // ⌘5 and ⌘6, the numbers the Mac sidebar gives every destination.
        primaryTabButton(.today, key: "1")
        primaryTabButton(.calendar, key: "2")
        primaryTabButton(.tasks, key: "3")
        primaryTabButton(.review, key: "4")
        destinationButton(.habits)
        destinationButton(.memory)

        Divider()

        Button(MobileCommandTitles.newCapture) {
          store.isPresentingCapture = true
        }
        .keyboardShortcut("n", modifiers: .command)
      }

      // The system inserts its own "Settings…" (⌘,) app command; replacing that
      // group with ours keeps the platform shortcut without a duplicate.
      CommandGroup(replacing: .appSettings) {
        destinationButton(.settings)
      }
    }

    private func primaryTabButton(_ tab: MobileTab, key: Character) -> some View {
      Button(MobileCommandTitles.title(for: tab)) {
        store.openPrimaryShortcutTab(tab)
      }
      .keyboardShortcut(KeyEquivalent(key), modifiers: .command)
    }

    @ViewBuilder
    private func destinationButton(_ destination: MobileDestination) -> some View {
      let button = Button(MobileCommandTitles.title(for: destination)) {
        store.openShortcutDestination(destination)
      }
      if let key = destination.keyboardShortcutKey {
        button.keyboardShortcut(KeyEquivalent(key), modifiers: .command)
      } else {
        button
      }
    }
  }
#endif

#if os(iOS)
  /// Measures the original launcher in each window without reserving canvas
  /// space. The shared Flow component decides which original overlay intersects.
  @MainActor
  private struct LorvexHanlinLauncherOverlay<Launcher: View>: ViewModifier {
    let usesOverlay: Bool
    let launcherIsVisible: Bool
    let bottomClearance: CGFloat
    let launcher: Launcher
    @State private var launcherFrame: CGRect?
    @State private var bottomControlsOwner: UUID?
    @State private var bottomControlsFrame: CGRect?
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.pixelLength) private var pixelLength

    init(usesOverlay: Bool, launcherIsVisible: Bool, bottomClearance: CGFloat, launcher: Launcher) {
      self.usesOverlay = usesOverlay
      self.launcherIsVisible = launcherIsVisible
      self.bottomClearance = bottomClearance
      self.launcher = launcher
    }

    func body(content: Content) -> some View {
      content
        .environment(\.lorvexTaskWorkspaceGraphOverlayExclusionFrame,
          usesOverlay && launcherIsVisible ? launcherFrame : nil)
        .environment(\.lorvexTaskWorkspaceGraphBottomControlsReporter,
          usesOverlay && launcherIsVisible ? reportBottomControls : nil)
        .overlay(alignment: .bottomTrailing) {
          if usesOverlay {
            GeometryReader { geometry in
              launcher
                .onGeometryChange(for: CGRect.self) { geometry in
                  geometry.frame(in: .global)
                } action: { frame in
                  launcherFrame = frame
                }
                .padding(.horizontal, LorvexDesign.Spacing.hanlinLauncherHorizontalInset)
                .padding(.bottom, launcherBottomPadding(in: geometry.frame(in: .global)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
          }
        }
        .onChange(of: usesOverlay && launcherIsVisible) { _, visible in
          if !visible {
            launcherFrame = nil
            bottomControlsOwner = nil
            bottomControlsFrame = nil
          }
        }
        .onDisappear {
          launcherFrame = nil
          bottomControlsOwner = nil
          bottomControlsFrame = nil
        }
    }

    private func reportBottomControls(owner: UUID, frame: CGRect?) {
      if let frame, Self.valid(frame) {
        bottomControlsOwner = owner
        bottomControlsFrame = frame
      } else if bottomControlsOwner == owner {
        bottomControlsOwner = nil
        bottomControlsFrame = nil
      }
    }

    /// Uses the unshifted host bounds and the original launcher's measured size.
    /// Moving it cannot feed its shifted y-coordinate back into the next padding.
    private func launcherBottomPadding(in container: CGRect) -> CGFloat {
      guard launcherIsVisible, Self.valid(container),
        let footer = bottomControlsFrame, Self.valid(footer),
        let launcherFrame, Self.valid(launcherFrame) else { return bottomClearance }
      let horizontalInset = LorvexDesign.Spacing.hanlinLauncherHorizontalInset
      let x = layoutDirection == .rightToLeft ? container.minX + horizontalInset
        : container.maxX - horizontalInset - launcherFrame.width
      let original = CGRect(x: x,
        y: container.maxY - bottomClearance - launcherFrame.height,
        width: launcherFrame.width, height: launcherFrame.height)
      let gap = pixelLength.isFinite ? max(0, pixelLength) : 0
      guard original.maxX > footer.minX, original.minX < footer.maxX,
        original.maxY > footer.minY - gap, container.intersects(footer) else { return bottomClearance }
      let required = max(bottomClearance, container.maxY - footer.minY + gap)
      let availableLift = max(0, container.height - launcherFrame.height - bottomClearance)
      return bottomClearance + min(required - bottomClearance, availableLift)
    }

    private static func valid(_ frame: CGRect) -> Bool {
      !frame.isEmpty && !frame.isNull && !frame.isInfinite
        && frame.minX.isFinite && frame.minY.isFinite
        && frame.maxX.isFinite && frame.maxY.isFinite
    }
  }
#endif
