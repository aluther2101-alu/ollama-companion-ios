#if os(iOS)
import Combine
import Foundation
import OllamaCompanionCore
import SwiftUI

public struct PendingScannedPdfPrompt: Identifiable, Sendable {
    public let id = UUID()
    public let sourceURL: URL
    public let displayName: String
    public let pageCount: Int
}

public struct PendingTofuPrompt: Identifiable, Sendable {
    public let id = UUID()
    public let draftProfile: ServerProfile
    public let plainSecretInput: String?
    public let certInfo: CertificateUntrustedInfo
}

public struct DraftChatParameters: Equatable, Sendable {
    public var modelName: String = ""
    public var personaId: String? = "builtin_assistant"
    public var systemPromptOverride: String?
    public var numCtx: Int = 8192
    public var temperature: Double = 0.7
    public var keepAlive: String = "5m"
    public var thinkingEnabled: Bool = true

    public init() {}
}

/// Manueller Dependency-Injection-Container ohne Reflection-Overhead inkl. Start-Hygiene (DSGVO TTL & Cache-Cleanup).
public final class IOSAppContainer: @unchecked Sendable {
    public let database: SQLiteDatabase
    public let secretStore: KeychainSecretStore
    public let preferencesStore: AppPreferencesStore
    public let attachmentStorage: AttachmentStorageManager
    public let transport: URLSessionTofuTransport
    public let apiClient: OllamaApiClient
    public let webPageExtractor: WebPageTextExtractor
    public let chatExporter: ChatExporter
    public let streamOrchestrator: ChatStreamOrchestrator
    public let attachmentImporter: IOSAttachmentImporter
    public let backgroundGuard: IOSBackgroundStreamGuard

    public init() {
        let fm = FileManager.default
        let appSupportBase = (try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fm.temporaryDirectory
        let cachesBase = (try? fm.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fm.temporaryDirectory

        let appDataRoot = appSupportBase.appendingPathComponent("OllamaCompanion", isDirectory: true)
        let cacheRoot = cachesBase.appendingPathComponent("OllamaCompanionCache", isDirectory: true)

        self.attachmentStorage = AttachmentStorageManager(appDataRootURL: appDataRoot, cacheRootURL: cacheRoot)
        let dbPath = appDataRoot.appendingPathComponent("ollama_companion.sqlite3").path
        if let openedDb = try? SQLiteDatabase(databasePath: dbPath) {
            self.database = openedDb
        } else if let inMemoryDb = try? SQLiteDatabase(databasePath: ":memory:") {
            self.database = inMemoryDb
        } else {
            preconditionFailure("Kritischer Fehler: Weder Dateisystem- noch In-Memory-SQLite konnte initialisiert werden.")
        }

        self.secretStore = KeychainSecretStore()
        let prefsStore = AppPreferencesStore(storageDirectoryURL: appDataRoot, secretStore: secretStore)
        self.preferencesStore = prefsStore

        let tofuTransport = URLSessionTofuTransport()
        self.transport = tofuTransport
        self.apiClient = OllamaApiClient(
            transport: tofuTransport,
            secretProvider: { profile in prefsStore.readSecret(for: profile) },
            httpsOnlyProvider: { prefsStore.currentHttpsOnlyFlag }
        )
        self.webPageExtractor = WebPageTextExtractor()
        self.chatExporter = ChatExporter(database: database, attachmentStorage: attachmentStorage)
        self.backgroundGuard = IOSBackgroundStreamGuard()

        let orchestrator = ChatStreamOrchestrator(
            database: database,
            apiClient: apiClient,
            attachmentStorage: attachmentStorage
        )
        let bgGuard = self.backgroundGuard
        orchestrator.onBackgroundStreamStarted = { model in
            bgGuard.beginIfNeeded(modelName: model)
        }
        orchestrator.onBackgroundStreamEnded = {
            bgGuard.endIfNeeded()
        }
        self.streamOrchestrator = orchestrator
        self.attachmentImporter = IOSAttachmentImporter(storage: attachmentStorage)

        performStartupHygiene()
    }

    private func performStartupHygiene() {
        try? database.insertPersonasIgnore(DefaultPersonas.all())
        attachmentStorage.cleanupTransientCaches()
        let retention = preferencesStore.currentSettings.retentionDays
        if retention > 0 {
            _ = try? streamOrchestrator.purgeExpiredChats(retentionDays: retention)
        }
    }
}

@MainActor
public final class MainWorkspaceViewModel: ObservableObject {
    @Published public private(set) var settings: AppSettings
    @Published public private(set) var profiles: [ServerProfile]
    @Published public private(set) var personas: [PersonaEntity] = []
    @Published public private(set) var visibleChats: [ChatEntity] = []
    @Published public private(set) var activeMessages: [MessageEntity] = []
    @Published public private(set) var activeStream: ActiveStreamState?
    @Published public private(set) var availableModels: [ModelInfo] = []
    @Published public private(set) var isLoadingModels: Bool = false

    @Published public var selectedChatId: String? {
        didSet { reloadActiveConversation() }
    }
    @Published public var isIncognitoMode: Bool = false {
        didSet { reloadActiveConversation() }
    }
    @Published public var searchQuery: String = "" {
        didSet { reloadChatsList() }
    }
    @Published public var draftInputText: String = ""
    @Published public var pendingAttachments: [AttachmentPayload] = []
    @Published public var draftParameters = DraftChatParameters()

    @Published public var pendingScannedPdfPrompt: PendingScannedPdfPrompt?
    @Published public var pendingTofuPrompt: PendingTofuPrompt?
    @Published public var connectionStatusMessage: String?
    @Published public var bannerErrorMessage: String?
    @Published public var exportedShareFileURL: URL?

    public let container: IOSAppContainer
    public let speechController: IOSSpeechController

    public init(container: IOSAppContainer, speechController: IOSSpeechController) {
        self.container = container
        self.speechController = speechController
        self.settings = container.preferencesStore.currentSettings
        self.profiles = container.preferencesStore.currentProfiles
        syncDefaultParametersFromActiveProfile()
        reloadPersonas()
        reloadChatsList()
        reloadActiveConversation()

        container.streamOrchestrator.onStateChanged = { [weak self] in
            Task { @MainActor in
                self?.syncOrchestratorState()
            }
        }
        container.streamOrchestrator.onCompletedAnswer = { [weak self] event in
            Task { @MainActor in
                guard let self else { return }
                if self.settings.autoReadTtsEnabled {
                    self.speechController.speakMarkdown(targetId: event.chatId, markdown: event.content)
                }
            }
        }
    }

    public var activeProfile: ServerProfile {
        container.preferencesStore.activeProfile()
    }

    public var effectiveModelName: String {
        if let activeChat = currentChatEntity, !activeChat.modelName.isEmpty {
            return activeChat.modelName
        }
        if !draftParameters.modelName.isEmpty {
            return draftParameters.modelName
        }
        if !activeProfile.defaultModel.isEmpty {
            return activeProfile.defaultModel
        }
        return availableModels.first?.name ?? ""
    }

    public var activeModelInfo: ModelInfo? {
        let name = effectiveModelName
        return availableModels.first(where: { $0.name == name })
    }

    public var isCloudRelayActive: Bool {
        ModelInfo.isCloudRelayModelName(effectiveModelName)
    }

    public var currentChatEntity: ChatEntity? {
        if isIncognitoMode {
            return container.streamOrchestrator.incognitoSession.chat
        }
        guard let selectedChatId else { return nil }
        return try? container.database.fetchChat(byId: selectedChatId)
    }

    public var detectedUrlsInDraft: [String] {
        container.webPageExtractor.detectUrlsInText(draftInputText)
    }

    public var contextAssessment: ContextWindowAssessment {
        let chat = currentChatEntity
        let numCtx = chat?.numCtx ?? draftParameters.numCtx
        let sysPrompt: String?
        if let chat {
            sysPrompt = container.streamOrchestrator.resolveSystemPrompt(for: chat)
        } else if let overrideText = draftParameters.systemPromptOverride, !overrideText.isEmpty {
            sysPrompt = overrideText
        } else if let personaId = draftParameters.personaId {
            sysPrompt = personas.first(where: { $0.id == personaId })?.systemPrompt
        } else {
            sysPrompt = nil
        }

        return TokenEstimator.assess(
            systemPrompt: sysPrompt,
            history: activeMessages,
            draftText: draftInputText,
            pendingAttachments: pendingAttachments,
            configuredNumCtx: numCtx
        )
    }

    // MARK: - Actions

    public func refreshModelsFromActiveProfile() async {
        isLoadingModels = true
        bannerErrorMessage = nil
        defer { isLoadingModels = false }

        do {
            let models = try await container.apiClient.testConnectionAndFetchModels(profile: activeProfile)
            availableModels = models
            if draftParameters.modelName.isEmpty, let first = models.first {
                draftParameters.modelName = activeProfile.defaultModel.isEmpty ? first.name : activeProfile.defaultModel
            }
        } catch let certErr as UntrustedCertificateError {
            pendingTofuPrompt = PendingTofuPrompt(
                draftProfile: activeProfile,
                plainSecretInput: nil,
                certInfo: certErr.info
            )
        } catch {
            bannerErrorMessage = error.localizedDescription
        }
    }

    public func startNewChat() {
        isIncognitoMode = false
        selectedChatId = nil
        pendingAttachments = []
        syncDefaultParametersFromActiveProfile()
    }

    public func toggleIncognitoMode() {
        let next = !isIncognitoMode
        if next {
            container.streamOrchestrator.resetIncognitoSession(
                defaultModel: effectiveModelName,
                profile: activeProfile
            )
        }
        isIncognitoMode = next
    }

    public func sendCurrentDraft() async {
        let trimmedText = draftInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty || !pendingAttachments.isEmpty else { return }

        let model = effectiveModelName
        guard !model.isEmpty else {
            bannerErrorMessage = "Bitte wähle zuerst ein Sprachmodell oder prüfe die Serververbindung."
            return
        }

        let attachmentsToSend = pendingAttachments
        draftInputText = ""
        pendingAttachments = []

        let chat = currentChatEntity
        let supportsThinking = activeModelInfo?.supportsThinking
            ?? OllamaApiClient.detectCapabilitiesFallback(modelName: model).thinking

        do {
            let chatId = try await container.streamOrchestrator.sendUserMessage(
                existingChatId: isIncognitoMode ? nil : selectedChatId,
                isIncognito: isIncognitoMode,
                profile: activeProfile,
                modelName: model,
                modelSupportsThinking: supportsThinking,
                userText: trimmedText,
                attachments: attachmentsToSend,
                personaId: chat?.personaId ?? draftParameters.personaId,
                systemPromptOverride: chat?.systemPromptOverride ?? draftParameters.systemPromptOverride,
                numCtx: chat?.numCtx ?? draftParameters.numCtx,
                temperature: chat?.temperature ?? draftParameters.temperature,
                keepAlive: chat?.keepAlive ?? draftParameters.keepAlive,
                thinkingEnabled: chat?.thinkingEnabled ?? draftParameters.thinkingEnabled
            )
            if !isIncognitoMode {
                selectedChatId = chatId
            }
            reloadChatsList()
            reloadActiveConversation()
        } catch {
            bannerErrorMessage = error.localizedDescription
        }
    }

    public func stopGeneration() {
        container.streamOrchestrator.cancelActiveStream()
    }

    public func editMessage(_ message: MessageEntity, newText: String) async {
        let model = effectiveModelName
        let supportsThinking = activeModelInfo?.supportsThinking
            ?? OllamaApiClient.detectCapabilitiesFallback(modelName: model).thinking
        try? await container.streamOrchestrator.editUserMessageAndRegenerate(
            targetMessage: message,
            newText: newText,
            isIncognito: isIncognitoMode,
            profile: activeProfile,
            modelSupportsThinking: supportsThinking
        )
    }

    public func regenerateMessage(_ message: MessageEntity) async {
        let model = effectiveModelName
        let supportsThinking = activeModelInfo?.supportsThinking
            ?? OllamaApiClient.detectCapabilitiesFallback(modelName: model).thinking
        try? await container.streamOrchestrator.regenerateAssistantResponse(
            assistantMessage: message,
            isIncognito: isIncognitoMode,
            profile: activeProfile,
            modelSupportsThinking: supportsThinking
        )
    }

    public func applyRecommendedContextWindow() {
        let recommended = contextAssessment.recommendedNumCtx
        updateActiveParameters { params in
            params.numCtx = recommended
        }
    }

    public func updateActiveParameters(_ mutate: (inout DraftChatParameters) -> Void) {
        var params = currentEffectiveParameters()
        mutate(&params)
        draftParameters = params

        if isIncognitoMode {
            container.streamOrchestrator.updateIncognitoConfig { chat in
                var copy = chat
                copy.modelName = params.modelName
                copy.personaId = params.personaId
                copy.systemPromptOverride = params.systemPromptOverride
                copy.numCtx = params.numCtx
                copy.temperature = params.temperature
                copy.keepAlive = params.keepAlive
                copy.thinkingEnabled = params.thinkingEnabled
                return copy
            }
        } else if let chatId = selectedChatId, var existing = try? container.database.fetchChat(byId: chatId) {
            existing.modelName = params.modelName
            existing.personaId = params.personaId
            existing.systemPromptOverride = params.systemPromptOverride
            existing.numCtx = params.numCtx
            existing.temperature = params.temperature
            existing.keepAlive = params.keepAlive
            existing.thinkingEnabled = params.thinkingEnabled
            try? container.database.upsertChat(existing)
            reloadChatsList()
        }
    }

    public func currentEffectiveParameters() -> DraftChatParameters {
        guard let chat = currentChatEntity else { return draftParameters }
        var p = DraftChatParameters()
        p.modelName = chat.modelName.isEmpty ? effectiveModelName : chat.modelName
        p.personaId = chat.personaId
        p.systemPromptOverride = chat.systemPromptOverride
        p.numCtx = chat.numCtx
        p.temperature = chat.temperature
        p.keepAlive = chat.keepAlive
        p.thinkingEnabled = chat.thinkingEnabled
        return p
    }

    public func unloadCurrentModelFromVram() async {
        let model = effectiveModelName
        guard !model.isEmpty else { return }
        do {
            try await container.apiClient.unloadModelFromVram(profile: activeProfile, modelName: model)
            connectionStatusMessage = "Modell „\(model)“ wurde aus dem Server-VRAM entladen."
        } catch {
            bannerErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Chats, Personas, Profiles & Attachments

    public func togglePinChat(_ chat: ChatEntity) {
        try? container.database.setChatPinned(chatId: chat.id, pinned: !chat.isPinned)
        reloadChatsList()
    }

    public func deleteChatConfirmed(_ chatId: String) {
        try? container.streamOrchestrator.deleteSingleChatPhysically(chatId: chatId)
        if selectedChatId == chatId {
            selectedChatId = nil
        }
        reloadChatsList()
        reloadActiveConversation()
    }

    public func purgeAllChatsConfirmed() {
        _ = try? container.streamOrchestrator.purgeAllLocalChats()
        selectedChatId = nil
        reloadChatsList()
        reloadActiveConversation()
    }

    public func saveCustomPersona(_ persona: PersonaEntity) {
        try? container.database.upsertPersona(persona)
        reloadPersonas()
    }

    public func deleteCustomPersonaConfirmed(_ personaId: String) {
        try? container.database.deleteCustomPersona(byId: personaId)
        if draftParameters.personaId == personaId {
            draftParameters.personaId = "builtin_assistant"
        }
        reloadPersonas()
    }

    public func saveServerProfile(_ profile: ServerProfile, plainSecret: String?) {
        do {
            try container.preferencesStore.saveProfile(profile, plainSecretInput: plainSecret)
            profiles = container.preferencesStore.currentProfiles
            settings = container.preferencesStore.currentSettings
        } catch {
            bannerErrorMessage = error.localizedDescription
        }
    }

    public func selectActiveProfile(_ profileId: String) {
        container.preferencesStore.setActiveProfile(id: profileId)
        settings = container.preferencesStore.currentSettings
        syncDefaultParametersFromActiveProfile()
        Task { await refreshModelsFromActiveProfile() }
    }

    public func deleteServerProfileConfirmed(_ profileId: String) {
        container.preferencesStore.deleteProfile(id: profileId)
        profiles = container.preferencesStore.currentProfiles
        settings = container.preferencesStore.currentSettings
    }

    public func testProfileConnection(_ profile: ServerProfile, plainSecret: String?) async {
        connectionStatusMessage = nil
        do {
            let models = try await container.apiClient.testConnectionAndFetchModels(
                profile: profile,
                plainSecretOverride: (plainSecret?.isEmpty == false) ? plainSecret : nil
            )
            connectionStatusMessage = "Verbindung erfolgreich (\(models.count) Modelle gefunden)."
        } catch let certErr as UntrustedCertificateError {
            pendingTofuPrompt = PendingTofuPrompt(
                draftProfile: profile,
                plainSecretInput: plainSecret,
                certInfo: certErr.info
            )
        } catch {
            connectionStatusMessage = "Fehler: \(error.localizedDescription)"
        }
    }

    public func trustPendingTofuCertificate() async {
        guard let prompt = pendingTofuPrompt else { return }
        pendingTofuPrompt = nil
        var pinned = prompt.draftProfile
        pinned.pinnedCertSha256 = prompt.certInfo.sha256Fingerprint
        saveServerProfile(pinned, plainSecret: prompt.plainSecretInput)
        await testProfileConnection(pinned, plainSecret: prompt.plainSecretInput)
    }

    public func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        container.preferencesStore.updateSettings(mutate)
        settings = container.preferencesStore.currentSettings
        if settings.retentionDays > 0 {
            _ = try? container.streamOrchestrator.purgeExpiredChats(retentionDays: settings.retentionDays)
            reloadChatsList()
        }
    }

    public func importFileAttachment(from url: URL) {
        let ext = url.pathExtension.lowercased()
        do {
            if ext == "pdf" {
                switch try container.attachmentImporter.inspectAndExtractPdf(from: url) {
                case .textReady(let payload):
                    pendingAttachments.append(payload)
                case .scannedPdfDetected(let sourceURL, let displayName, let pageCount):
                    pendingScannedPdfPrompt = PendingScannedPdfPrompt(
                        sourceURL: sourceURL,
                        displayName: displayName,
                        pageCount: pageCount
                    )
                }
            } else if ["jpg", "jpeg", "png", "heic", "webp", "gif"].contains(ext) {
                let payload = try container.attachmentImporter.loadScaledImage(from: url)
                pendingAttachments.append(payload)
            } else {
                let payload = try container.attachmentImporter.loadTextOrCodeFile(from: url)
                pendingAttachments.append(payload)
            }
        } catch {
            bannerErrorMessage = error.localizedDescription
        }
    }

    public func importPhotoData(_ data: Data, fileName: String = "foto.jpg") {
        do {
            let payload = try container.attachmentImporter.loadScaledImage(from: data, fileName: fileName)
            pendingAttachments.append(payload)
        } catch {
            bannerErrorMessage = error.localizedDescription
        }
    }

    public func confirmRenderScannedPdf() {
        guard let prompt = pendingScannedPdfPrompt else { return }
        pendingScannedPdfPrompt = nil
        do {
            let rendered = try container.attachmentImporter.renderScannedPdfPages(
                from: prompt.sourceURL,
                displayName: prompt.displayName
            )
            pendingAttachments.append(contentsOf: rendered)
        } catch {
            bannerErrorMessage = error.localizedDescription
        }
    }

    public func removePendingAttachment(_ attachment: AttachmentPayload) {
        pendingAttachments.removeAll(where: { $0.id == attachment.id })
        container.attachmentStorage.deleteAttachmentFiles([attachment])
    }

    public func fetchUrlAttachment(_ urlString: String) async {
        do {
            let payload = try await container.webPageExtractor.fetchReadableContent(targetUrl: urlString)
            pendingAttachments.append(payload)
        } catch {
            bannerErrorMessage = error.localizedDescription
        }
    }

    public func exportSingleChatMarkdown(chatId: String) {
        exportedShareFileURL = try? container.chatExporter.writeMarkdownExportFile(chatId: chatId)
    }

    public func exportFullBackupJson() -> URL? {
        try? container.chatExporter.writeJsonBackupExportFile()
    }

    public func importFullBackupJson(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let count = try container.chatExporter.importJsonBackup(from: data)
            reloadPersonas()
            reloadChatsList()
            connectionStatusMessage = "\(count) Chats erfolgreich aus Backup importiert."
        } catch {
            bannerErrorMessage = "Backup-Import fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    public func handleIncomingExternalURL(_ url: URL) {
        if url.isFileURL {
            importFileAttachment(from: url)
        } else if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let sharedText = components.queryItems?.first(where: { $0.name == "prompt" || $0.name == "text" })?.value {
            draftInputText = sharedText
        }
    }

    // MARK: - Private Reloads

    private func syncDefaultParametersFromActiveProfile() {
        let profile = activeProfile
        draftParameters.modelName = profile.defaultModel
        draftParameters.numCtx = profile.defaultNumCtx
        draftParameters.temperature = profile.defaultTemperature
        draftParameters.keepAlive = profile.defaultKeepAlive
        draftParameters.thinkingEnabled = profile.enableThinkingByDefault
    }

    private func syncOrchestratorState() {
        activeStream = container.streamOrchestrator.activeStream
        reloadChatsList()
        reloadActiveConversation()
    }

    private func reloadPersonas() {
        personas = (try? container.database.fetchAllPersonas()) ?? DefaultPersonas.all()
    }

    private func reloadChatsList() {
        if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            visibleChats = (try? container.database.fetchAllChats()) ?? []
        } else {
            visibleChats = (try? container.database.searchChats(query: searchQuery)) ?? []
        }
    }

    private func reloadActiveConversation() {
        if isIncognitoMode {
            activeMessages = container.streamOrchestrator.incognitoSession.messages
        } else if let chatId = selectedChatId {
            activeMessages = (try? container.database.fetchMessages(forChatId: chatId)) ?? []
        } else {
            activeMessages = []
        }
    }
}
#endif
