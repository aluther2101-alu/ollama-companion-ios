import Foundation

/// Markdown-Einzelexport sowie portables JSON-Vollbackup (`FullAppBackup` v1 – kompatibel zwischen Android und iOS).
public final class ChatExporter: @unchecked Sendable {
    public static let maxBackupJsonChars = 25_000_000

    private let database: SQLiteDatabase
    private let attachmentStorage: AttachmentStorageManager

    public init(database: SQLiteDatabase, attachmentStorage: AttachmentStorageManager) {
        self.database = database
        self.attachmentStorage = attachmentStorage
    }

    public func formatChatAsMarkdown(chatId: String) throws -> String {
        guard let chat = try database.fetchChat(byId: chatId) else { return "" }
        let messages = try database.fetchMessages(forChatId: chatId)
        return buildMarkdown(chat: chat, messages: messages)
    }

    public func buildMarkdown(chat: ChatEntity, messages: [MessageEntity]) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm 'UTC'"
        let createdDate = Date(timeIntervalSince1970: Double(chat.createdAt) / 1000.0)

        var lines: [String] = []
        lines.append("# \(chat.title)")
        lines.append("")
        let modelLabel = chat.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "unbekannt" : chat.modelName
        lines.append("- **Modell:** `\(modelLabel)`")
        lines.append("- **Erstellt:** \(formatter.string(from: createdDate))")
        lines.append("- **Kontext (`num_ctx`):** \(chat.numCtx) | **Temperature:** \(String(format: "%.2f", chat.temperature))")
        if let sys = chat.systemPromptOverride, !sys.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("")
            lines.append("> **System-Prompt:** \(sys)")
        }
        lines.append("")
        lines.append("---")
        lines.append("")

        for msg in messages {
            let heading: String
            switch msg.role {
            case "user": heading = "### Du"
            case "assistant": heading = "### Assistent"
            default: heading = "### System"
            }
            lines.append(heading)
            lines.append("")
            if !msg.thinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("<details>")
                lines.append("<summary>Gedankengang (Thinking)</summary>")
                lines.append("")
                lines.append(msg.thinking.trimmingCharacters(in: .whitespacesAndNewlines))
                lines.append("")
                lines.append("</details>")
                lines.append("")
            }
            lines.append(msg.content.trimmingCharacters(in: .whitespacesAndNewlines))
            if let tps = msg.tokensPerSecond {
                lines.append("")
                lines.append("_\(String(format: "%.1f", tps)) Tokens/s_")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    public func writeMarkdownExportFile(chatId: String) throws -> URL? {
        guard let chat = try database.fetchChat(byId: chatId) else { return nil }
        let markdown = try formatChatAsMarkdown(chatId: chatId)
        let safeTitle = chat.title
            .replacingOccurrences(of: #"[^a-zA-Z0-9äöüÄÖÜß_-]+"#, with: "_", options: .regularExpression)
        let prefix = String(safeTitle.prefix(48)).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let baseName = prefix.isEmpty ? "chat" : prefix
        return try writeExportFile(fileName: "\(baseName).md", content: markdown)
    }

    public func exportAllAsJsonString() throws -> String {
        let chats = try database.fetchAllChats()
        var exportedChats: [ExportedChat] = []
        exportedChats.reserveCapacity(chats.count)

        for chat in chats {
            let msgs = try database.fetchMessages(forChatId: chat.id).map { msg in
                ExportedMessage(
                    id: msg.id,
                    orderIndex: msg.orderIndex,
                    role: msg.role,
                    content: msg.content,
                    thinking: msg.thinking,
                    attachmentsJson: portableAttachmentsJson(msg.attachmentsJson),
                    createdAt: msg.createdAt,
                    tokensPerSecond: msg.tokensPerSecond,
                    evalCount: msg.evalCount,
                    promptEvalCount: msg.promptEvalCount,
                    totalDurationMs: msg.totalDurationMs,
                    isError: msg.isError
                )
            }
            exportedChats.append(
                ExportedChat(
                    id: chat.id,
                    title: chat.title,
                    modelName: chat.modelName,
                    personaId: chat.personaId,
                    systemPromptOverride: chat.systemPromptOverride,
                    numCtx: chat.numCtx,
                    temperature: chat.temperature,
                    keepAlive: chat.keepAlive,
                    thinkingEnabled: chat.thinkingEnabled,
                    isPinned: chat.isPinned,
                    createdAt: chat.createdAt,
                    updatedAt: chat.updatedAt,
                    messages: msgs
                )
            )
        }

        let customPersonas = try database.fetchAllPersonas()
            .filter { !$0.isBuiltIn }
            .map {
                ExportedPersona(
                    id: $0.id,
                    name: $0.name,
                    description: $0.description,
                    systemPrompt: $0.systemPrompt,
                    defaultTemperature: $0.defaultTemperature
                )
            }

        let backup = FullAppBackup(
            exportedAtEpochMs: ChatEntity.nowEpochMs(),
            version: 1,
            chats: exportedChats,
            customPersonas: customPersonas
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(backup)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    public func writeJsonBackupExportFile() throws -> URL {
        let payload = try exportAllAsJsonString()
        return try writeExportFile(fileName: "ollama_companion_backup.json", content: payload)
    }

    @discardableResult
    public func importJsonBackup(from rawData: Data) throws -> Int {
        let bounded = BoundedTextReader.readUpTo(rawData, maxBytes: Self.maxBackupJsonChars * 2, maxChars: Self.maxBackupJsonChars)
        return try importJsonBackup(rawJson: bounded)
    }

    @discardableResult
    public func importJsonBackup(rawJson: String) throws -> Int {
        let bounded = BoundedTextReader.readUpTo(rawJson, maxChars: Self.maxBackupJsonChars)
        let backup = try JSONDecoder().decode(FullAppBackup.self, from: Data(bounded.utf8))

        for persona in backup.customPersonas {
            try database.upsertPersona(
                PersonaEntity(
                    id: persona.id,
                    name: persona.name,
                    description: persona.description,
                    systemPrompt: persona.systemPrompt,
                    defaultTemperature: persona.defaultTemperature,
                    isBuiltIn: false
                )
            )
        }

        for chat in backup.chats {
            try database.upsertChat(
                ChatEntity(
                    id: chat.id,
                    title: chat.title,
                    serverProfileId: nil,
                    modelName: chat.modelName,
                    personaId: chat.personaId,
                    systemPromptOverride: chat.systemPromptOverride,
                    numCtx: chat.numCtx,
                    temperature: chat.temperature,
                    keepAlive: chat.keepAlive,
                    thinkingEnabled: chat.thinkingEnabled,
                    isPinned: chat.isPinned,
                    createdAt: chat.createdAt,
                    updatedAt: chat.updatedAt
                )
            )
            try database.deleteAllMessages(forChatId: chat.id)
            let sorted = chat.messages.sorted(by: { $0.orderIndex < $1.orderIndex })
            for (idx, msg) in sorted.enumerated() {
                let restoredAttachments = restoreImportedAttachmentsJson(msg.attachmentsJson)
                try database.upsertMessageWithFts(
                    MessageEntity(
                        id: msg.id,
                        chatId: chat.id,
                        orderIndex: idx,
                        role: msg.role,
                        content: msg.content,
                        thinking: msg.thinking,
                        attachmentsJson: restoredAttachments,
                        createdAt: msg.createdAt,
                        tokensPerSecond: msg.tokensPerSecond,
                        evalCount: msg.evalCount,
                        promptEvalCount: msg.promptEvalCount,
                        totalDurationMs: msg.totalDurationMs,
                        isError: msg.isError
                    )
                )
            }
        }
        return backup.chats.count
    }

    private func portableAttachmentsJson(_ rawJson: String) -> String {
        guard !rawJson.isEmpty, rawJson != "[]",
              let decoded = try? JSONDecoder().decode([AttachmentPayload].self, from: Data(rawJson.utf8)),
              !decoded.isEmpty else {
            return "[]"
        }
        let portable = decoded.map { att -> AttachmentPayload in
            let hydrated = attachmentStorage.resolveText(for: att)
            return AttachmentPayload(
                id: att.id,
                name: att.name,
                mimeType: att.mimeType,
                kind: att.kind,
                extractedText: hydrated,
                localTextPath: nil,
                base64Image: nil,
                localPreviewPath: nil,
                estimatedTokens: att.estimatedTokens
            )
        }
        guard let data = try? JSONEncoder().encode(portable) else { return "[]" }
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    private func restoreImportedAttachmentsJson(_ rawJson: String) -> String {
        guard !rawJson.isEmpty, rawJson != "[]",
              let decoded = try? JSONDecoder().decode([AttachmentPayload].self, from: Data(rawJson.utf8)),
              !decoded.isEmpty else {
            return "[]"
        }
        let promoted = attachmentStorage.promoteForPersistentChat(decoded)
        guard let data = try? JSONEncoder().encode(promoted) else { return "[]" }
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    private func writeExportFile(fileName: String, content: String) throws -> URL {
        let url = attachmentStorage.exportsCacheDirectory.appendingPathComponent(fileName)
        let data = Data(content.utf8)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
        return url
    }
}
