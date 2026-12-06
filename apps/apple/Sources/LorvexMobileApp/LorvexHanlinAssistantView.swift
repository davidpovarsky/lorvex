import Security
import LorvexMobile
import SwiftUI
import LorvexCore
import LorvexHanlinAgent
import HanlinChatUI
import Observation
#if os(iOS)
import HanlinChatPresentation
#endif

/// Per-host panel state: sheet/inspector are presentations of this same conversation.
@MainActor @Observable
final class LorvexHanlinPanelState {
    var prepared = false
    var didRestore = false
    var quickDraft = ""
    struct QuickPrompt {
        let text: String
        let localAccountID: String?
        let provider: String
        let expectedScope: LorvexHanlinConversationScope?
    }
    var pendingQuickPrompt: QuickPrompt?
    var showChatGPTAccountSettings = false
    var showCloudAccountSettings = false
    var showRemoteBridgeSettings = false
    var showModelSettings = false
    var apiToken = ""
    var configuredToken = ""
    var configuredProfileID: String?
    var configurationError: String?
    var draftProvider = "OpenRouter"
    var draftModelID = ""
    var draftEndpoint = ""
    var isSavingSettings = false
    var pendingSendID: UUID?
    var pendingSend: _Concurrency.Task<Void, Never>?
    #if canImport(UIKit)
    let composerDraft = HanlinComposerDraft()
    var unconfiguredDraft = ""
    struct DraftTransfer {
        let scope: LorvexHanlinConversationScope
        let text: String
    }
    var pendingDraftTransfer: DraftTransfer?
    #endif

    static func quickScope(localAccountID: String?, provider: String, endpoint: String,
                           chatGPTAccountID: String?) -> LorvexHanlinConversationScope? {
        let accountID: String?
        if provider == "ChatGPT" { accountID = chatGPTAccountID }
        else {
            let credential = LorvexHanlinKeychain.read()
            guard !credential.isEmpty else { return nil }
            accountID = try? LorvexHanlinProviderProfileKeychain.profileID(
                provider: provider, endpoint: endpoint, credential: credential)
        }
        guard let accountID else { return nil }
        return .init(lorvexAccountID: localAccountID, provider: provider,
                     endpoint: provider == "ChatGPT" ? "https://api.openai.com/v1" : endpoint,
                     providerAccountID: accountID)
    }

    func cancelPendingSend() {
        pendingSendID = nil
        pendingSend?.cancel()
        pendingSend = nil
    }

    func close() {
        cancelPendingSend()
        pendingQuickPrompt = nil
        prepared = false
        didRestore = false
        showModelSettings = false
        showRemoteBridgeSettings = false
        showCloudAccountSettings = false
        showChatGPTAccountSettings = false
    }
}

@MainActor
struct LorvexHanlinAssistantView: View {
    private let assistant: LorvexHanlinAssistantState
    @Bindable var panel: LorvexHanlinPanelState
    private var showChatGPTAccountSettings: Bool { get { panel.showChatGPTAccountSettings } nonmutating set { panel.showChatGPTAccountSettings = newValue } }
    private var showRemoteBridgeSettings: Bool { get { panel.showRemoteBridgeSettings } nonmutating set { panel.showRemoteBridgeSettings = newValue } }
    private var showModelSettings: Bool { get { panel.showModelSettings } nonmutating set { panel.showModelSettings = newValue } }
    private var apiToken: String { get { panel.apiToken } nonmutating set { panel.apiToken = newValue } }
    private var configuredToken: String { get { panel.configuredToken } nonmutating set { panel.configuredToken = newValue } }
    private var configuredProfileID: String? { get { panel.configuredProfileID } nonmutating set { panel.configuredProfileID = newValue } }
    private var configurationError: String? { get { panel.configurationError } nonmutating set { panel.configurationError = newValue } }
    private var draftProvider: String { get { panel.draftProvider } nonmutating set { panel.draftProvider = newValue } }
    private var draftModelID: String { get { panel.draftModelID } nonmutating set { panel.draftModelID = newValue } }
    private var draftEndpoint: String { get { panel.draftEndpoint } nonmutating set { panel.draftEndpoint = newValue } }
    private var isSavingSettings: Bool { get { panel.isSavingSettings } nonmutating set { panel.isSavingSettings = newValue } }
    private var pendingSendID: UUID? { get { panel.pendingSendID } nonmutating set { panel.pendingSendID = newValue } }
    private var pendingSend: _Concurrency.Task<Void, Never>? { get { panel.pendingSend } nonmutating set { panel.pendingSend = newValue } }
    #if canImport(UIKit)
    private var unconfiguredDraft: String { get { panel.unconfiguredDraft } nonmutating set { panel.unconfiguredDraft = newValue } }
    private var pendingDraftTransfer: LorvexHanlinPanelState.DraftTransfer? { get { panel.pendingDraftTransfer } nonmutating set { panel.pendingDraftTransfer = newValue } }
    private var composerDraft: HanlinComposerDraft { panel.composerDraft }
    #endif
    private let store: MobileStore
    private let remoteBridge: LorvexRemoteBridgeState
    private let cloudAccount: LorvexCloudAccountState?
    private let chatGPTAccount: LorvexChatGPTAccountState

    @AppStorage("lorvex.hanlin.provider") private var provider = "OpenRouter"
    @AppStorage("lorvex.hanlin.model") private var modelID = ""
    @AppStorage("lorvex.hanlin.endpoint") private var endpoint = "https://openrouter.ai/api/v1"

    init(assistant: LorvexHanlinAssistantState, store: MobileStore, remoteBridge: LorvexRemoteBridgeState,
         cloudAccount: LorvexCloudAccountState?,
         chatGPTAccount: LorvexChatGPTAccountState, panel: LorvexHanlinPanelState) {
        self.assistant = assistant; self.store = store; self.remoteBridge = remoteBridge
        self.cloudAccount = cloudAccount; self.chatGPTAccount = chatGPTAccount; self.panel = panel
    }

    var body: some View {
        Group {
                #if canImport(UIKit)
                if assistant.conversationScope == conversationScope {
                    LorvexHanlinChatWorkspace(assistant: assistant, store: store, draft: composerDraft,
                        modelName: provider == "ChatGPT" ? chatGPTAccount.selectedModelID : modelID,
                        showModelSettings: { openModelSettings() },
                        showRemoteBridgeSettings: openMCPSettings,
                        send: send)
                } else {
                    ProgressView("Opening conversation…")
                }
                #else
                MobileEmptyState(icon: "ipad", title: String(localized: "Hanlin AI"),
                    message: String(localized: "Open the original Hanlin chat in the Lorvex iPad or iPhone app."))
                    .detailPlaceholder()
                #endif
            }
            .onAppear { if !panel.prepared { loadCredential(); panel.prepared = true } }
            .task(id: conversationScope) { await restoreConversation() }
            #if canImport(UIKit)
            .onChange(of: composerDraft.text) { [scope = conversationScope] _, text in
                if let scope { assistant.updateDraft(text, scope: scope) }
                else if assistant.conversationScope == nil && !assistant.isRestoringConversation {
                    unconfiguredDraft = text
                }
            }
            #endif
            .onChange(of: chatGPTAccount.sessionRevision) { _, _ in
                guard provider == "ChatGPT" else { return }
                cancelPendingSend()
                _Concurrency.Task { await assistant.cancel() }
            }
            .sheet(isPresented: $panel.showModelSettings) {
                settings
            }
            .sheet(isPresented: $panel.showRemoteBridgeSettings) {
                LorvexRemoteBridgeSettingsView(bridge: remoteBridge)
            }
            .sheet(isPresented: $panel.showCloudAccountSettings) {
                if let cloudAccount {
                    LorvexCloudAccountSettingsView(cloud: cloudAccount, legacyBridge: remoteBridge)
                }
            }
            #if canImport(UIKit)
            .sheet(isPresented: $panel.showChatGPTAccountSettings) {
                NavigationStack {
                    LorvexChatGPTPlanSettingsView(account: chatGPTAccount)
                }
            }
            #endif
        .chatMotionPreferences()
    }

    private var conversationScope: LorvexHanlinConversationScope? {
        let accountID: String?
        if provider == "ChatGPT" {
            #if canImport(UIKit)
            accountID = chatGPTAccount.activeAccountID
            #else
            accountID = nil
            #endif
        } else { accountID = configuredProfileID }
        guard let accountID else { return nil }
        return .init(lorvexAccountID: cloudAccount?.accountID, provider: provider,
                     endpoint: provider == "ChatGPT" ? "https://api.openai.com/v1" : endpoint,
                     providerAccountID: accountID)
    }

    private func restoreConversation() async {
        let scope = conversationScope
        if panel.didRestore, assistant.conversationScope == scope, assistant.isConversationReady {
            consumeQuickPrompt(scope: scope)
            return
        }
        cancelPendingSend()
        await assistant.selectConversation(scope)
        guard !_Concurrency.Task<Never, Never>.isCancelled, conversationScope == scope else { return }
        #if canImport(UIKit)
        if scope == nil { composerDraft.text = unconfiguredDraft }
        else {
            if let transfer = pendingDraftTransfer, transfer.scope == scope,
               assistant.isConversationReady {
                if assistant.draft.isEmpty { assistant.updateDraft(transfer.text, scope: scope) }
                pendingDraftTransfer = nil
            }
            composerDraft.text = assistant.draft
        }
        #endif
        panel.didRestore = true
        consumeQuickPrompt(scope: scope)
    }

    private func consumeQuickPrompt(scope: LorvexHanlinConversationScope?) {
        #if canImport(UIKit)
        guard let pending = panel.pendingQuickPrompt else { return }
        guard pending.localAccountID == cloudAccount?.accountID,
              pending.provider == provider else {
            panel.pendingQuickPrompt = nil
            return
        }
        if let expected = pending.expectedScope {
            guard let scope else { return }
            guard expected == scope else {
                panel.pendingQuickPrompt = nil
                return
            }
        }
        panel.pendingQuickPrompt = nil
        composerDraft.text = pending.text
        if let scope, pending.expectedScope == scope, assistant.conversationScope == scope, assistant.isConversationReady,
           (provider == "ChatGPT" ? chatGPTAccount.canUsePlan : !configuredToken.isEmpty && !modelID.isEmpty) {
            send()
        }
        #endif
    }

    private func retainUnconfiguredDraft(provider: String, endpoint: String, profileID: String?) {
        #if canImport(UIKit)
        guard conversationScope == nil, let profileID, !composerDraft.text.isEmpty else { return }
        let scope = LorvexHanlinConversationScope(lorvexAccountID: cloudAccount?.accountID,
            provider: provider, endpoint: endpoint, providerAccountID: profileID)
        pendingDraftTransfer = .init(scope: scope, text: composerDraft.text)
        #endif
    }

    private func cancelPendingSend() {
        // Revoke ownership before cancellation can resume a suspended credential lookup.
        panel.cancelPendingSend()
    }

    private func openMCPSettings() {
        if cloudAccount != nil { panel.showCloudAccountSettings = true }
        else { showRemoteBridgeSettings = true }
    }

    private func loadCredential() {
        #if DEBUG
        if LorvexHanlinWorkspaceAcceptance.isEnabled {
            // The opt-in simulator fixture never reads or writes a Keychain token.
            provider = "Other"
            modelID = LorvexHanlinWorkspaceAcceptance.modelID
            endpoint = LorvexHanlinWorkspaceAcceptance.endpoint
            apiToken = LorvexHanlinWorkspaceAcceptance.credential
            configuredToken = apiToken
            configuredProfileID = "native-workspace-acceptance"
            return
        }
        #endif
        apiToken = LorvexHanlinKeychain.read()
        configuredToken = apiToken
        do {
            if provider == "ChatGPT" { configuredProfileID = nil }
            else {
                configuredProfileID = try LorvexHanlinProviderProfileKeychain.profileID(
                    provider: provider, endpoint: endpoint, credential: configuredToken)
            }
        } catch {
            configuredProfileID = nil
            configurationError = String(localized: "Keychain could not securely store this credential.")
        }
        if modelID.isEmpty { openModelSettings() }
    }

    private var settings: some View {
        NavigationStack {
            Form {
                Section("AI provider") {
                    Picker("Provider", selection: $panel.draftProvider) {
                        Text("OpenRouter").tag("OpenRouter")
                        Text("OpenAI").tag("OpenAI")
                        Text("ChatGPT account").tag("ChatGPT")
                        Text("Anthropic").tag("Anthropic")
                        Text("Google").tag("Google")
                        Text("Other compatible").tag("Other")
                    }
                    .accessibilityIdentifier("hanlin.model.provider")
                    if draftProvider == "ChatGPT" {
                        #if canImport(UIKit)
                        Label(chatGPTAccount.status, systemImage:"person.crop.circle")
                        NavigationLink("Connect / manage ChatGPT account") {
                            LorvexChatGPTPlanSettingsView(account: chatGPTAccount)
                        }
                        .accessibilityIdentifier("hanlin.chatgpt.settings")
                        if chatGPTAccount.canUsePlan {
                            Text(String(localized: "Selected: ") + chatGPTAccount.selectedModelID)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        #else
                        Text("ChatGPT account login is available in Lorvex on iPad.")
                        #endif
                    } else {
                        TextField("Model identifier", text: $panel.draftModelID)
                            .autocorrectionDisabled()
                        TextField("HTTPS API base URL", text: $panel.draftEndpoint)
                            .autocorrectionDisabled()
                        SecureField("API key", text: $panel.apiToken)
                            .autocorrectionDisabled()
                        Text("Your API key is stored only in the iPad Keychain.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let configurationError {
                    Text(configurationError).foregroundStyle(.red)
                }
            }
            .disabled(isSavingSettings)
            .navigationTitle("Hanlin model settings")
            .interactiveDismissDisabled(isSavingSettings)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        apiToken = configuredToken
                        showModelSettings = false
                    }.disabled(isSavingSettings)
                    .accessibilityIdentifier("hanlin.model.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: saveSettings).disabled(isSavingSettings)
                }
            }
        }
    }

    private func openModelSettings() {
        guard !showModelSettings else { return }
        // Initialize a new draft once per presentation. Returning from account
        // authorization must preserve the selected provider and navigation.
        prepareSettings()
        showModelSettings = true
    }

    private func prepareSettings() {
        draftProvider = provider; draftModelID = modelID; draftEndpoint = endpoint
        apiToken = configuredToken; configurationError = nil
    }

    private func saveSettings() {
        if draftProvider == "ChatGPT" {
            guard !isSavingSettings, chatGPTAccount.canUsePlan,
                  !chatGPTAccount.selectedModelID.isEmpty else {
                configurationError = String(localized: "Sign in and select an eligible ChatGPT model first.")
                return
            }
            isSavingSettings = true
            cancelPendingSend()
            let revision = chatGPTAccount.sessionRevision
            let selectedModel = chatGPTAccount.selectedModelID
            _Concurrency.Task {
                await assistant.cancel()
                guard chatGPTAccount.sessionRevision == revision, chatGPTAccount.canUsePlan else {
                    configurationError = String(localized: "Sign in and select an eligible ChatGPT model first.")
                    isSavingSettings = false
                    return
                }
                #if canImport(UIKit)
                retainUnconfiguredDraft(provider: "ChatGPT", endpoint: "https://api.openai.com/v1",
                    profileID: chatGPTAccount.activeAccountID)
                #endif
                provider = "ChatGPT"
                modelID = selectedModel
                endpoint = "https://api.openai.com/v1"
                configurationError = nil
                isSavingSettings = false
                showModelSettings = false
            }
            return
        }
        guard !isSavingSettings, let url = URL(string: draftEndpoint),
              url.scheme == "https", url.host != nil, !draftModelID.isEmpty else {
            configurationError = String(localized: "Enter an HTTPS endpoint and a model identifier.")
            return
        }
        do {
            let selectedProfileID = try LorvexHanlinProviderProfileKeychain.profileID(
                provider: draftProvider, endpoint: draftEndpoint, credential: apiToken)
            try LorvexHanlinKeychain.save(apiToken)
            // Stop the previous owner before the newly saved configuration is
            // exposed to another send. Cancellation of settings leaves the
            // persisted provider/model/endpoint unchanged.
            isSavingSettings = true
            cancelPendingSend()
            let selectedProvider = draftProvider, selectedModel = draftModelID
            let selectedEndpoint = draftEndpoint, selectedCredential = apiToken
            _Concurrency.Task {
                await assistant.cancel()
                retainUnconfiguredDraft(provider: selectedProvider, endpoint: selectedEndpoint,
                    profileID: selectedProfileID)
                provider = selectedProvider; modelID = selectedModel; endpoint = selectedEndpoint
                configuredToken = selectedCredential; configuredProfileID = selectedProfileID
                configurationError = nil
                isSavingSettings = false; showModelSettings = false
            }
        } catch {
            configurationError = String(localized: "Keychain could not securely store this credential.")
        }
    }

    #if canImport(UIKit)
    private func send() {
        let text = composerDraft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !assistant.isRunning, pendingSendID == nil else { return }
        guard let selectedScope = conversationScope else {
            if provider == "ChatGPT" { showChatGPTAccountSettings = true }
            else { openModelSettings() }
            return
        }
        guard assistant.isConversationReady, assistant.conversationScope == selectedScope else { return }
        if provider == "ChatGPT" {
            guard chatGPTAccount.canUsePlan else {
                showChatGPTAccountSettings = true
                return
            }
            let requestID = UUID()
            pendingSendID = requestID
            pendingSend = _Concurrency.Task {
                defer {
                    if pendingSendID == requestID { pendingSendID = nil; pendingSend = nil }
                }
                do {
                    let credential = try await chatGPTAccount.accessForInference()
                    try _Concurrency.Task<Never, Never>.checkCancellation()
                    guard pendingSendID == requestID, conversationScope == selectedScope else { return }
                    if composerDraft.text.trimmingCharacters(in: .whitespacesAndNewlines) == text {
                        composerDraft.text = ""
                    }
                    modelID = credential.modelID
                    await assistant.send(text, modelID: credential.modelID,
                        endpoint: "https://api.openai.com/v1",
                        credential: credential.token, provider: "ChatGPT", scope: selectedScope)
                } catch is CancellationError {
                    // Preserve the unsent draft when the user closes the assistant.
                } catch {
                    guard pendingSendID == requestID else { return }
                    configurationError = LorvexHanlinErrorMessage.description(for: error)
                    chatGPTAccount.reportConnectionError(error)
                    showChatGPTAccountSettings = true
                }
            }
            return
        }
        guard !modelID.isEmpty, !configuredToken.isEmpty else {
            openModelSettings()
            return
        }
        let requestID = UUID()
        let selectedModel = modelID, selectedEndpoint = endpoint
        let selectedCredential = configuredToken, selectedProvider = provider
        pendingSendID = requestID
        pendingSend = _Concurrency.Task {
            defer {
                if pendingSendID == requestID { pendingSendID = nil; pendingSend = nil }
            }
            guard pendingSendID == requestID, conversationScope == selectedScope,
                  !_Concurrency.Task<Never, Never>.isCancelled else { return }
            if composerDraft.text.trimmingCharacters(in: .whitespacesAndNewlines) == text {
                composerDraft.text = ""
            }
            await assistant.send(text, modelID: selectedModel, endpoint: selectedEndpoint,
                                 credential: selectedCredential, provider: selectedProvider, scope: selectedScope)
        }
    }
    #endif
}

private enum LorvexHanlinKeychain {
    private static let service = "com.itorah.lorvex.hanlin-agent"
    private static let account = "current-provider-api-key"

    static func read() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let bytes = result as? Data, let text = String(data: bytes, encoding: .utf8)
        else { return "" }
        return text
    }

    static func save(_ value: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
            }
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else {
            // A failed replacement must retain the working credential.
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(updated))
        }
        let item = query.merging(attributes) { _, new in new }
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(added))
        }
    }
}
