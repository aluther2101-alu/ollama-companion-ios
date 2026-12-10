import Foundation

public struct ActiveStreamState: Equatable, Sendable {
    public var chatId: String
    public var isIncognito: Bool
    public var modelName: String
    public var visibleContent: String
    public var thinkingContent: String
    public var statusText: String
    public var startedAtMs: Int64

    public init(
        chatId: String,
        isIncognito: Bool,
        modelName: String,
        visibleContent: String = "",
        thinkingContent: String = "",
        statusText: String = "Verbinde mit Ollama…",
        startedAtMs: Int64 = ChatEntity.nowEpochMs()
    ) {
        self.chatId = chatId
        self.isIncognito = isIncognito
        self.modelName = modelName
        self.visibleContent = visibleContent
        self.thinkingContent = thinkingContent
        self.statusText = statusText
        self.startedAtMs = startedAtMs
    }
}

public struct IncognitoSession: Equatable, Sendable {
    public var chat: ChatEntity
    public var messages: [MessageEntity]

    public init(
        chat: ChatEntity = ChatEntity(
            id: "incognito-\(UUID().uuidString.lowercased())",
            title: "Inkognito-Chat",
            serverProfileId: nil,
            modelName: ""
        ),
        messages: [MessageEntity] = []
    ) {
        self.chat = chat
        self.messages = messages
    }
}

public struct CompletedAnswerEvent: Equatable, Sendable {
    public var chatId: String
    public var content: String

    public init(chatId: String, content: String) {
        self.chatId = chatId
        self.content = content
    }
}

/// Lifecycle-unabhängiger Streaming- & Sitzungs-Orchestrator für persistente SQLite-Chats
/// sowie reine RAM-Inkognito-Sitzungen (DSGVO Art. 25 Privacy by Design).
public final class ChatStreamOrchestrator: @unchecked Sendable {
    private let stateLock = NSLock()
    private let database: SQLiteDatabase
    private let apiClient: OllamaApiClient
    private let attachmentStorage: AttachmentStorageManager

    private var _activeStream: ActiveStreamState?
    private var _incognitoSession = IncognitoSession()
    private var activeTask: Task<Void, Never>?

    public var onStateChanged: (@Sendable () -> Void)?
    public var onCompletedAnswer: (@Sendable (CompletedAnswerEvent) -> Void)?
    public var onBackgroundStreamStarted: (@Sendable (String) -> Void)?
    public var onBackgroundStreamEnded: (@Sendable () -> Void)?

    public init(
        database: SQLiteDatabase,
        apiClient: OllamaApiClient,
        attachmentStorage: AttachmentStorageManager
    ) {
        self.database = database
        self.apiClient = apiClient
        self.attachmentStorage = attachmentStorage
    }

    public var activeStream: ActiveStreamState? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _activeStream
    }

    public var incognitoSession: IncognitoSession {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _incognitoSession
    }

    public func resetIncognitoSession(defaultModel: String = "", profile: ServerProfile? = nil) {
        if activeStream?.isIncognito == true {
            cancelActiveStream()
        }
        let previousMessages = incognitoSession.messages
        if !previousMessages.isEmpty {
            deleteMessageAttachments(previousMessages)
        }
        let fresh = IncognitoSession(
            chat: ChatEntity(
                id: "incognito-\(UUID().uuidString.lowercased())",
                title: "Inkognito-Chat",
                serverProfileId: profile?.id,
                modelName: defaultModel,
                numCtx: profile?.defaultNumCtx ?? 8192,
                temperature: profile?.defaultTemperature ?? 0.7,
                keepAlive: profile?.defaultKeepAlive ?? "5m",
                thinkingEnabled: profile?.enableThinkingByDefault ?? true
            ),
            messages: []
        )
        stateLock.lock()
        _incognitoSession = fresh
        stateLock.unlock()
        notifyStateChanged()
    }

    public func updateIncognitoConfig(_ transform: (ChatEntity) -> ChatEntity) {
        stateLock.lock()
        _incognitoSession.chat = transform(_incognitoSession.chat)
        stateLock.unlock()
        notifyStateChanged()
    }

    public func cancelActiveStream() {
        stateLock.lock()
        let task = activeTask
        activeTask = nil
        _activeStream = nil
        stateLock.unlock()
        task?.cancel()
        onBackgroundStreamEnded?()
        notifyStateChanged()
    }

    public func deleteMessageAttachments(_ messages: [MessageEntity]) {
        let decoder = JSONDecoder()
        for entity in messages {
            guard !entity.attachmentsJson.isEmpty, entity.attachmentsJson != "[]",
                  let decoded = try? decoder.decode([AttachmentPayload].self, from: Data(entity.attachmentsJson.utf8)),
                  !decoded.isEmpty else {
                continue
            }
            attachmentStorage.deleteAttachmentFiles(decoded)
        }
    }

    public func deleteSingleChatPhysically(chatId: String) throws {
        if activeStream?.chatId == chatId {
            cancelActiveStream()
        }
        let msgs = try database.fetchMessages(forChatId: chatId)
        deleteMessageAttachments(msgs)
        try database.deleteChat(byId: chatId)
        notifyStateChanged()
    }

    /// DSGVO-Aufbewahrungskonzept: Löscht nicht angepinnte Chats physisch inkl. FTS5-Index und Anhängen,
    /// deren letzte Aktivität älter als `retentionDays` Tage ist.
    @discardableResult
    public func purgeExpiredChats(retentionDays: Int, nowEpochMs: Int64 = ChatEntity.nowEpochMs()) throws -> Int {
        guard retentionDays > 0 else { return 0 }
        let cutoff = nowEpochMs - Int64(retentionDays) * 24 * 60 * 60 * 1000
        let expired = try database.fetchExpiredUnpinnedChats(cutoffEpochMs: cutoff)
        for chat in expired {
            let msgs = try database.fetchMessages(forChatId: chat.id)
            deleteMessageAttachments(msgs)
            try database.deleteChat(byId: chat.id)
        }
        if !expired.isEmpty {
            notifyStateChanged()
        }
        return expired.count
    }

    @discardableResult
    public func purgeAllLocalChats() throws -> Int {
        if activeStream?.isIncognito == false {
            cancelActiveStream()
        }
        let count = try database.fetchAllChats().count
        try database.deleteAllChats()
        attachmentStorage.deleteAllPersistentAttachments()
        notifyStateChanged()
        return count
    }

    @discardableResult
    public func sendUserMessage(
        existingChatId: String?,
        isIncognito: Bool,
        profile: ServerProfile,
        modelName: String,
        modelSupportsThinking: Bool,
        userText: String,
        attachments: [AttachmentPayload],
        personaId: String?,
        systemPromptOverride: String?,
        numCtx: Int,
        temperature: Double,
        keepAlive: String,
        thinkingEnabled: Bool,
        awaitCompletion: Bool = false
    ) async throws -> String {
        cancelActiveStream()

        let storedAttachments = isIncognito
            ? attachments
            : attachmentStorage.promoteForPersistentChat(attachments)
        let attachmentsData = (try? JSONEncoder().encode(storedAttachments)) ?? Data("[]".utf8)
        let attachmentsEncoded = String(data: attachmentsData, encoding: .utf8) ?? "[]"

        let firstUserLine = userText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines)
            .first
            .map { String($0.prefix(48)) }
            .flatMap { $0.isEmpty ? nil : $0 }
        let fallbackTitle = firstUserLine
            ?? storedAttachments.first.map { String($0.name.prefix(48)) }
            ?? "Neuer Chat"

        if isIncognito {
            var current = incognitoSession
            current.chat.serverProfileId = profile.id
            current.chat.modelName = modelName
            current.chat.personaId = personaId
            current.chat.systemPromptOverride = systemPromptOverride
            current.chat.numCtx = numCtx
            current.chat.temperature = temperature
            current.chat.keepAlive = keepAlive
            current.chat.thinkingEnabled = thinkingEnabled
            current.chat.updatedAt = ChatEntity.nowEpochMs()

            let userMsg = MessageEntity(
                chatId: current.chat.id,
                orderIndex: current.messages.count,
                role: "user",
                content: userText.trimmingCharacters(in: .whitespacesAndNewlines),
                attachmentsJson: attachmentsEncoded
            )
            current.messages.append(userMsg)
            stateLock.withLock {
                _incognitoSession = current
            }
            notifyStateChanged()

            let job = launchStreamTask(
                chat: current.chat,
                isIncognito: true,
                profile: profile,
                modelSupportsThinking: modelSupportsThinking,
                shouldAutoTitle: false
            )
            if awaitCompletion { await job.value }
            return current.chat.id
        }

        let isBrandNew = (existingChatId == nil)
        var chat: ChatEntity
        if let existingChatId, let loaded = try database.fetchChat(byId: existingChatId) {
            chat = loaded
        } else {
            chat = ChatEntity(
                id: existingChatId ?? UUID().uuidString.lowercased(),
                title: fallbackTitle,
                serverProfileId: profile.id,
                modelName: modelName
            )
        }
        chat.serverProfileId = profile.id
        chat.modelName = modelName
        chat.personaId = personaId
        chat.systemPromptOverride = systemPromptOverride
        chat.numCtx = numCtx
        chat.temperature = temperature
        chat.keepAlive = keepAlive
        chat.thinkingEnabled = thinkingEnabled
        chat.updatedAt = ChatEntity.nowEpochMs()

        try database.upsertChat(chat)
        let nextOrder = try database.nextOrderIndex(forChatId: chat.id)
        let userMessage = MessageEntity(
            chatId: chat.id,
            orderIndex: nextOrder,
            role: "user",
            content: userText.trimmingCharacters(in: .whitespacesAndNewlines),
            attachmentsJson: attachmentsEncoded
        )
        try database.upsertMessageWithFts(userMessage)
        notifyStateChanged()

        let job = launchStreamTask(
            chat: chat,
            isIncognito: false,
            profile: profile,
            modelSupportsThinking: modelSupportsThinking,
            shouldAutoTitle: isBrandNew && !userText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
        if awaitCompletion { await job.value }
        return chat.id
    }

    public func editUserMessageAndRegenerate(
        targetMessage: MessageEntity,
        newText: String,
        isIncognito: Bool,
        profile: ServerProfile,
        modelSupportsThinking: Bool,
        awaitCompletion: Bool = false
    ) async throws {
        cancelActiveStream()
        if isIncognito {
            var session = incognitoSession
            let removed = session.messages.filter { $0.orderIndex > targetMessage.orderIndex }
            deleteMessageAttachments(removed)
            let kept = session.messages.filter { $0.orderIndex < targetMessage.orderIndex }
            var edited = targetMessage
            edited.content = newText.trimmingCharacters(in: .whitespacesAndNewlines)
            edited.createdAt = ChatEntity.nowEpochMs()
            session.messages = kept + [edited]
            stateLock.withLock {
                _incognitoSession = session
            }
            notifyStateChanged()

            let job = launchStreamTask(
                chat: session.chat,
                isIncognito: true,
                profile: profile,
                modelSupportsThinking: modelSupportsThinking,
                shouldAutoTitle: false
            )
            if awaitCompletion { await job.value }
        } else {
            guard let chat = try database.fetchChat(byId: targetMessage.chatId) else { return }
            let existing = try database.fetchMessages(forChatId: chat.id)
            let removed = existing.filter { $0.orderIndex > targetMessage.orderIndex }
            deleteMessageAttachments(removed)
            try database.truncateMessages(chatId: chat.id, fromOrderIndex: targetMessage.orderIndex)

            var edited = targetMessage
            edited.content = newText.trimmingCharacters(in: .whitespacesAndNewlines)
            edited.createdAt = ChatEntity.nowEpochMs()
            try database.upsertMessageWithFts(edited)
            try database.touchChat(chatId: chat.id)
            notifyStateChanged()

            let job = launchStreamTask(
                chat: chat,
                isIncognito: false,
                profile: profile,
                modelSupportsThinking: modelSupportsThinking,
                shouldAutoTitle: false
            )
            if awaitCompletion { await job.value }
        }
    }

    public func regenerateAssistantResponse(
        assistantMessage: MessageEntity,
        isIncognito: Bool,
        profile: ServerProfile,
        modelSupportsThinking: Bool,
        awaitCompletion: Bool = false
    ) async throws {
        cancelActiveStream()
        if isIncognito {
            var session = incognitoSession
            let removed = session.messages.filter { $0.orderIndex >= assistantMessage.orderIndex }
            deleteMessageAttachments(removed)
            session.messages = session.messages.filter { $0.orderIndex < assistantMessage.orderIndex }
            stateLock.withLock {
                _incognitoSession = session
            }
            notifyStateChanged()

            let job = launchStreamTask(
                chat: session.chat,
                isIncognito: true,
                profile: profile,
                modelSupportsThinking: modelSupportsThinking,
                shouldAutoTitle: false
            )
            if awaitCompletion { await job.value }
        } else {
            guard let chat = try database.fetchChat(byId: assistantMessage.chatId) else { return }
            let existing = try database.fetchMessages(forChatId: chat.id)
            let removed = existing.filter { $0.orderIndex >= assistantMessage.orderIndex }
            deleteMessageAttachments(removed)
            try database.truncateMessages(chatId: chat.id, fromOrderIndex: assistantMessage.orderIndex)
            try database.touchChat(chatId: chat.id)
            notifyStateChanged()

            let job = launchStreamTask(
                chat: chat,
                isIncognito: false,
                profile: profile,
                modelSupportsThinking: modelSupportsThinking,
                shouldAutoTitle: false
            )
            if awaitCompletion { await job.value }
        }
    }

    // MARK: - Internal Streaming Execution

    @discardableResult
    private func launchStreamTask(
        chat: ChatEntity,
        isIncognito: Bool,
        profile: ServerProfile,
        modelSupportsThinking: Bool,
        shouldAutoTitle: Bool
    ) -> Task<Void, Never> {
        let initialState = ActiveStreamState(
            chatId: chat.id,
            isIncognito: isIncognito,
            modelName: chat.modelName,
            statusText: "Modell lädt / denkt nach…"
        )
        stateLock.lock()
        _activeStream = initialState
        stateLock.unlock()
        onBackgroundStreamStarted?(chat.modelName)
        notifyStateChanged()

        let task = Task { [weak self] in
            guard let self else { return }
            var partialVisible = ""
            var partialThinking = ""

            defer {
                self.stateLock.withLock {
                    self._activeStream = nil
                    self.activeTask = nil
                }
                self.onBackgroundStreamEnded?()
                self.notifyStateChanged()
            }

            do {
                let history: [MessageEntity]
                if isIncognito {
                    history = self.incognitoSession.messages
                } else {
                    history = try self.database.fetchMessages(forChatId: chat.id)
                }

                let systemPrompt = self.resolveSystemPrompt(for: chat)
                let dtoMessages = self.buildOllamaMessages(systemPrompt: systemPrompt, history: history)

                let request = OllamaChatRequest(
                    model: chat.modelName,
                    messages: dtoMessages,
                    stream: true,
                    think: modelSupportsThinking ? chat.thinkingEnabled : nil,
                    keepAlive: chat.keepAlive.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "5m" : chat.keepAlive,
                    options: OllamaOptionsDto(
                        numCtx: chat.numCtx,
                        temperature: chat.temperature
                    )
                )

                var completedStats: (
                    visible: String,
                    thinking: String,
                    tps: Double?,
                    evalCount: Int?,
                    promptEvalCount: Int?,
                    durationMs: Int64?
                )?

                for try await event in self.apiClient.streamChat(profile: profile, requestPayload: request) {
                    try Task.checkCancellation()
                    switch event {
                    case .connecting:
                        self.updateActiveStream { $0.statusText = "Verbinde mit \(profile.name)…" }
                    case .delta(let fullVisible, let fullThinking):
                        partialVisible = fullVisible
                        partialThinking = fullThinking
                        let status = (partialVisible.isEmpty && !partialThinking.isEmpty)
                            ? "Modell denkt nach…"
                            : "Empfange Antwort…"
                        self.updateActiveStream {
                            $0.visibleContent = partialVisible
                            $0.thinkingContent = partialThinking
                            $0.statusText = status
                        }
                    case .completed(let finalVis, let finalThink, let tps, let evalCnt, let promptCnt, let durMs):
                        completedStats = (finalVis, finalThink, tps, evalCnt, promptCnt, durMs)
                    }
                }

                if Task.isCancelled {
                    throw CancellationError()
                }

                let finalContent = completedStats?.visible ?? partialVisible
                let finalThinking = completedStats?.thinking ?? partialThinking
                let persistedText: String
                if finalContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    persistedText = finalThinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "_Leere Antwort vom Modell._"
                        : "_Keine separate Endantwort ausgegeben._"
                } else {
                    persistedText = finalContent
                }

                try self.persistAssistantTurn(
                    chat: chat,
                    isIncognito: isIncognito,
                    content: persistedText,
                    thinking: finalThinking,
                    tokensPerSecond: completedStats?.tps,
                    evalCount: completedStats?.evalCount,
                    promptEvalCount: completedStats?.promptEvalCount,
                    totalDurationMs: completedStats?.durationMs,
                    isError: false
                )

                if !finalContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.onCompletedAnswer?(CompletedAnswerEvent(chatId: chat.id, content: finalContent))
                }

                if shouldAutoTitle && !isIncognito {
                    let firstUserText = history.first(where: { $0.role == "user" })?.content ?? ""
                    if firstUserText.count > 18,
                       let generated = await self.apiClient.generateShortTitle(
                           profile: profile,
                           modelName: chat.modelName,
                           firstUserMessage: firstUserText
                       ) {
                        try? self.database.updateChatTitle(chatId: chat.id, title: generated)
                        self.notifyStateChanged()
                    }
                }
            } catch is CancellationError {
                if !partialVisible.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !partialThinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let abortedText = partialVisible.isEmpty
                        ? "_[Generierung abgebrochen]_"
                        : "\(partialVisible)\n\n_[Generierung abgebrochen]_"
                    try? self.persistAssistantTurn(
                        chat: chat,
                        isIncognito: isIncognito,
                        content: abortedText,
                        thinking: partialThinking,
                        tokensPerSecond: nil,
                        evalCount: nil,
                        promptEvalCount: nil,
                        totalDurationMs: nil,
                        isError: false
                    )
                }
            } catch {
                try? self.persistAssistantTurn(
                    chat: chat,
                    isIncognito: isIncognito,
                    content: Self.formatUserFriendlyError(error, profile: profile, modelName: chat.modelName),
                    thinking: partialThinking,
                    tokensPerSecond: nil,
                    evalCount: nil,
                    promptEvalCount: nil,
                    totalDurationMs: nil,
                    isError: true
                )
            }
        }

        stateLock.lock()
        activeTask = task
        stateLock.unlock()
        return task
    }

    private func updateActiveStream(_ mutate: (inout ActiveStreamState) -> Void) {
        stateLock.lock()
        if var current = _activeStream {
            mutate(&current)
            _activeStream = current
        }
        stateLock.unlock()
        notifyStateChanged()
    }

    private func persistAssistantTurn(
        chat: ChatEntity,
        isIncognito: Bool,
        content: String,
        thinking: String,
        tokensPerSecond: Double?,
        evalCount: Int?,
        promptEvalCount: Int?,
        totalDurationMs: Int64?,
        isError: Bool
    ) throws {
        if isIncognito {
            stateLock.lock()
            let order = _incognitoSession.messages.count
            let msg = MessageEntity(
                chatId: chat.id,
                orderIndex: order,
                role: "assistant",
                content: content,
                thinking: thinking,
                tokensPerSecond: tokensPerSecond,
                evalCount: evalCount,
                promptEvalCount: promptEvalCount,
                totalDurationMs: totalDurationMs,
                isError: isError
            )
            _incognitoSession.messages.append(msg)
            stateLock.unlock()
            notifyStateChanged()
        } else {
            let nextOrder = try database.nextOrderIndex(forChatId: chat.id)
            let msg = MessageEntity(
                chatId: chat.id,
                orderIndex: nextOrder,
                role: "assistant",
                content: content,
                thinking: thinking,
                tokensPerSecond: tokensPerSecond,
                evalCount: evalCount,
                promptEvalCount: promptEvalCount,
                totalDurationMs: totalDurationMs,
                isError: isError
            )
            try database.upsertMessageWithFts(msg)
            try database.touchChat(chatId: chat.id)
            notifyStateChanged()
        }
    }

    public func resolveSystemPrompt(for chat: ChatEntity) -> String? {
        if let overrideText = chat.systemPromptOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
           !overrideText.isEmpty {
            return overrideText
        }
        guard let personaId = chat.personaId,
              let persona = try? database.fetchPersona(byId: personaId) else {
            return nil
        }
        let sys = persona.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return sys.isEmpty ? nil : sys
    }

    public func buildOllamaMessages(
        systemPrompt: String?,
        history: [MessageEntity]
    ) -> [OllamaChatMessageDto] {
        var list: [OllamaChatMessageDto] = []
        if let systemPrompt, !systemPrompt.isEmpty {
            list.append(OllamaChatMessageDto(role: "system", content: systemPrompt))
        }

        let decoder = JSONDecoder()
        for entity in history where !entity.isError {
            let attachments: [AttachmentPayload]
            if entity.attachmentsJson.isEmpty || entity.attachmentsJson == "[]" {
                attachments = []
            } else {
                attachments = (try? decoder.decode([AttachmentPayload].self, from: Data(entity.attachmentsJson.utf8))) ?? []
            }

            let images = attachments.compactMap { att -> String? in
                switch att.kind {
                case .image, .pdfScannedPage:
                    return attachmentStorage.resolveBase64Image(for: att)
                default:
                    return nil
                }
            }

            let contextBlocks = attachments.compactMap { att -> String? in
                switch att.kind {
                case .textFile, .pdfText, .urlContent:
                    guard let resolved = attachmentStorage.resolveText(for: att),
                          !resolved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        return nil
                    }
                    return "<kontext quelle=\"\(att.name)\">\n\(resolved)\n</kontext>"
                default:
                    return nil
                }
            }

            var fullContent = ""
            if !contextBlocks.isEmpty {
                fullContent.append(contextBlocks.joined(separator: "\n\n"))
                if !entity.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    fullContent.append("\n\n")
                }
            }
            fullContent.append(entity.content)

            list.append(
                OllamaChatMessageDto(
                    role: entity.role,
                    content: fullContent,
                    images: images.isEmpty ? nil : images
                )
            )
        }
        return list
    }

    public static func formatUserFriendlyError(
        _ error: Error,
        profile: ServerProfile,
        modelName: String
    ) -> String {
        let detail: String
        if let apiError = error as? OllamaApiError {
            switch apiError.httpCode {
            case 401, 403:
                detail = "Zugriff verweigert (HTTP \(apiError.httpCode ?? 401)). Bitte prüfe API-Key bzw. Zugangsdaten im Server-Profil."
            case 404:
                detail = "Modell „\(modelName)“ oder Endpunkt wurde auf dem Server nicht gefunden (HTTP 404)."
            default:
                detail = apiError.message
            }
        } else if let certError = error as? UntrustedCertificateError {
            detail = "Das TLS-Zertifikat von „\(profile.name)“ (\(certError.info.sha256Fingerprint)) wurde noch nicht per TOFU bestätigt."
        } else {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain {
                switch nsErr.code {
                case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet:
                    detail = "Der Server „\(profile.name)“ (\(profile.baseUrl)) ist nicht erreichbar. " +
                        "Prüfe, ob Ollama läuft und dein Gerät im selben Netzwerk/VPN verbunden ist."
                case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                    detail = "Der Hostname von „\(profile.name)“ konnte nicht aufgelöst werden. Prüfe die Server-URL oder WLAN-/DNS-Verbindung."
                case NSURLErrorTimedOut:
                    detail = "Zeitüberschreitung beim Warten auf „\(modelName)“. Große Modelle benötigen beim ersten Laden in den Speicher ggf. etwas länger."
                default:
                    detail = error.localizedDescription
                }
            } else {
                detail = error.localizedDescription
            }
        }
        return "**Verbindungs- oder Serverfehler:** \(detail)"
    }

    private func notifyStateChanged() {
        onStateChanged?()
    }
}
