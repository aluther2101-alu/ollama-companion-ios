import Foundation

public enum AuthType: String, Codable, CaseIterable, Sendable {
    case none = "NONE"
    case bearer = "BEARER"
    case basic = "BASIC"
}

public struct ServerProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var baseUrl: String
    public var authType: AuthType
    public var username: String
    public var hasStoredSecret: Bool
    public var pinnedCertSha256: String?
    public var defaultModel: String
    public var defaultNumCtx: Int
    public var defaultTemperature: Double
    public var defaultKeepAlive: String
    public var enableThinkingByDefault: Bool

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        baseUrl: String,
        authType: AuthType = .none,
        username: String = "",
        hasStoredSecret: Bool = false,
        pinnedCertSha256: String? = nil,
        defaultModel: String = "",
        defaultNumCtx: Int = 8192,
        defaultTemperature: Double = 0.7,
        defaultKeepAlive: String = "5m",
        enableThinkingByDefault: Bool = true
    ) {
        self.id = id
        self.name = name
        self.baseUrl = baseUrl
        self.authType = authType
        self.username = username
        self.hasStoredSecret = hasStoredSecret
        self.pinnedCertSha256 = pinnedCertSha256
        self.defaultModel = defaultModel
        self.defaultNumCtx = defaultNumCtx
        self.defaultTemperature = defaultTemperature
        self.defaultKeepAlive = defaultKeepAlive
        self.enableThinkingByDefault = enableThinkingByDefault
    }

    public var normalizedBaseUrl: String {
        var trimmed = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    public static func defaultLocalProfile() -> ServerProfile {
        ServerProfile(
            id: "default-lan-ollama",
            name: "Heimnetz Ollama (LAN)",
            baseUrl: "http://192.168.178.20:11434",
            authType: .none
        )
    }
}

public enum ThemeMode: String, Codable, CaseIterable, Sendable {
    case system = "SYSTEM"
    case light = "LIGHT"
    case dark = "DARK"
    case amoled = "AMOLED"
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var themeMode: ThemeMode
    public var biometricLockEnabled: Bool
    public var autoReadTtsEnabled: Bool
    public var enforceHttpsOnly: Bool
    public var preferOfflineSpeech: Bool
    public var retentionDays: Int
    public var activeProfileId: String?

    public init(
        themeMode: ThemeMode = .system,
        biometricLockEnabled: Bool = false,
        autoReadTtsEnabled: Bool = false,
        enforceHttpsOnly: Bool = false,
        preferOfflineSpeech: Bool = true,
        retentionDays: Int = 0,
        activeProfileId: String? = nil
    ) {
        self.themeMode = themeMode
        self.biometricLockEnabled = biometricLockEnabled
        self.autoReadTtsEnabled = autoReadTtsEnabled
        self.enforceHttpsOnly = enforceHttpsOnly
        self.preferOfflineSpeech = preferOfflineSpeech
        self.retentionDays = max(0, retentionDays)
        self.activeProfileId = activeProfileId
    }
}

public enum AttachmentKind: String, Codable, CaseIterable, Sendable {
    case image = "IMAGE"
    case textFile = "TEXT_FILE"
    case pdfText = "PDF_TEXT"
    case pdfScannedPage = "PDF_SCANNED_PAGE"
    case urlContent = "URL_CONTENT"
}

public struct AttachmentPayload: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var mimeType: String
    public var kind: AttachmentKind
    public var extractedText: String?
    public var localTextPath: String?
    public var base64Image: String?
    public var localPreviewPath: String?
    public var estimatedTokens: Int

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        mimeType: String,
        kind: AttachmentKind,
        extractedText: String? = nil,
        localTextPath: String? = nil,
        base64Image: String? = nil,
        localPreviewPath: String? = nil,
        estimatedTokens: Int = 0
    ) {
        self.id = id
        self.name = name
        self.mimeType = mimeType
        self.kind = kind
        self.extractedText = extractedText
        self.localTextPath = localTextPath
        self.base64Image = base64Image
        self.localPreviewPath = localPreviewPath
        self.estimatedTokens = estimatedTokens
    }
}

public struct ModelInfo: Codable, Equatable, Identifiable, Sendable {
    public var id: String { name }
    public var name: String
    public var sizeBytes: Int64
    public var parameterSize: String
    public var quantizationLevel: String
    public var family: String
    public var supportsVision: Bool
    public var supportsThinking: Bool

    public init(
        name: String,
        sizeBytes: Int64 = 0,
        parameterSize: String = "",
        quantizationLevel: String = "",
        family: String = "",
        supportsVision: Bool = false,
        supportsThinking: Bool = false
    ) {
        self.name = name
        self.sizeBytes = sizeBytes
        self.parameterSize = parameterSize
        self.quantizationLevel = quantizationLevel
        self.family = family
        self.supportsVision = supportsVision
        self.supportsThinking = supportsThinking
    }

    public var isCloudRelay: Bool {
        Self.isCloudRelayModelName(name)
    }

    public static func isCloudRelayModelName(_ modelName: String) -> Bool {
        let lower = modelName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasSuffix(":cloud") || lower.contains(":cloud-") || lower.hasSuffix("-cloud")
    }
}

public struct ChatEntity: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var serverProfileId: String?
    public var modelName: String
    public var personaId: String?
    public var systemPromptOverride: String?
    public var numCtx: Int
    public var temperature: Double
    public var keepAlive: String
    public var thinkingEnabled: Bool
    public var isPinned: Bool
    public var createdAt: Int64
    public var updatedAt: Int64

    public init(
        id: String = UUID().uuidString.lowercased(),
        title: String,
        serverProfileId: String? = nil,
        modelName: String,
        personaId: String? = nil,
        systemPromptOverride: String? = nil,
        numCtx: Int = 8192,
        temperature: Double = 0.7,
        keepAlive: String = "5m",
        thinkingEnabled: Bool = true,
        isPinned: Bool = false,
        createdAt: Int64 = Self.nowEpochMs(),
        updatedAt: Int64 = Self.nowEpochMs()
    ) {
        self.id = id
        self.title = title
        self.serverProfileId = serverProfileId
        self.modelName = modelName
        self.personaId = personaId
        self.systemPromptOverride = systemPromptOverride
        self.numCtx = numCtx
        self.temperature = temperature
        self.keepAlive = keepAlive
        self.thinkingEnabled = thinkingEnabled
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public static func nowEpochMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000.0)
    }
}

public struct MessageEntity: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var chatId: String
    public var orderIndex: Int
    public var role: String
    public var content: String
    public var thinking: String
    public var attachmentsJson: String
    public var createdAt: Int64
    public var tokensPerSecond: Double?
    public var evalCount: Int?
    public var promptEvalCount: Int?
    public var totalDurationMs: Int64?
    public var isError: Bool

    public init(
        id: String = UUID().uuidString.lowercased(),
        chatId: String,
        orderIndex: Int,
        role: String,
        content: String,
        thinking: String = "",
        attachmentsJson: String = "[]",
        createdAt: Int64 = ChatEntity.nowEpochMs(),
        tokensPerSecond: Double? = nil,
        evalCount: Int? = nil,
        promptEvalCount: Int? = nil,
        totalDurationMs: Int64? = nil,
        isError: Bool = false
    ) {
        self.id = id
        self.chatId = chatId
        self.orderIndex = orderIndex
        self.role = role
        self.content = content
        self.thinking = thinking
        self.attachmentsJson = attachmentsJson
        self.createdAt = createdAt
        self.tokensPerSecond = tokensPerSecond
        self.evalCount = evalCount
        self.promptEvalCount = promptEvalCount
        self.totalDurationMs = totalDurationMs
        self.isError = isError
    }
}

public struct PersonaEntity: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var description: String
    public var systemPrompt: String
    public var defaultTemperature: Double?
    public var isBuiltIn: Bool
    public var createdAt: Int64

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        description: String,
        systemPrompt: String,
        defaultTemperature: Double? = nil,
        isBuiltIn: Bool = false,
        createdAt: Int64 = ChatEntity.nowEpochMs()
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.systemPrompt = systemPrompt
        self.defaultTemperature = defaultTemperature
        self.isBuiltIn = isBuiltIn
        self.createdAt = createdAt
    }
}

public enum DefaultPersonas {
    public static func all() -> [PersonaEntity] {
        [
            PersonaEntity(
                id: "builtin_assistant",
                name: "Alltags-Assistent",
                description: "Präzise, hilfreiche Antworten auf Deutsch im Alltag.",
                systemPrompt: "Du bist ein hilfreicher, präziser KI-Assistent. " +
                    "Antworte klar strukturiert auf Deutsch, sofern nicht anders gewünscht.",
                defaultTemperature: 0.7,
                isBuiltIn: true,
                createdAt: 0
            ),
            PersonaEntity(
                id: "builtin_coder",
                name: "Senior Entwickler",
                description: "Sauberer Code, Architektur-Reviews und Fehlersuche.",
                systemPrompt: "Du bist ein erfahrener Senior-Softwarearchitekt. " +
                    "Liefere produktionsreifen, gut strukturierten Code, erkläre Hintergründe knapp " +
                    "und weise auf Sicherheits- oder Performance-Fallstricke hin.",
                defaultTemperature: 0.2,
                isBuiltIn: true,
                createdAt: 0
            ),
            PersonaEntity(
                id: "builtin_summarizer",
                name: "Zusammenfasser",
                description: "Komprimiert Artikel, PDFs und lange Texte auf Kernaussagen.",
                systemPrompt: "Fasse den übergebenen Inhalt präzise zusammen: " +
                    "Starte mit einer Kernaussage in 2 Sätzen, gefolgt von übersichtlichen Stichpunkten " +
                    "zu den wichtigsten Fakten und offenen Punkten.",
                defaultTemperature: 0.3,
                isBuiltIn: true,
                createdAt: 0
            ),
            PersonaEntity(
                id: "builtin_translator",
                name: "Übersetzer (DE ⇄ EN)",
                description: "Natürliche, idiomatische Übersetzungen zwischen Deutsch und Englisch.",
                systemPrompt: "Übersetze deutsche Texte idiomatisch ins Englische und anderssprachige " +
                    "Texte natürlich ins Deutsche. Bewahre Formatierungen (Markdown, Code-Blöcke) exakt bei.",
                defaultTemperature: 0.3,
                isBuiltIn: true,
                createdAt: 0
            ),
            PersonaEntity(
                id: "builtin_editor",
                name: "Lektor & Text-Optimierer",
                description: "Verbessert Stil, Rechtschreibung und Verständlichkeit.",
                systemPrompt: "Überarbeite den Text sprachlich, korrigiere Rechtschreibung und Grammatik " +
                    "und verbessere den Lesefluss, ohne die inhaltliche Aussage zu verfälschen. " +
                    "Zeige erst die optimierte Fassung und nenne darunter kurz die wichtigsten Verbesserungen.",
                defaultTemperature: 0.4,
                isBuiltIn: true,
                createdAt: 0
            )
        ]
    }
}

// MARK: - Cross-Platform Portable Backup DTOs (100% Schema-kompatibel mit Android FullAppBackup v1)

public struct ExportedMessage: Codable, Equatable, Sendable {
    public var id: String
    public var orderIndex: Int
    public var role: String
    public var content: String
    public var thinking: String
    public var attachmentsJson: String
    public var createdAt: Int64
    public var tokensPerSecond: Double?
    public var evalCount: Int?
    public var promptEvalCount: Int?
    public var totalDurationMs: Int64?
    public var isError: Bool

    public init(
        id: String,
        orderIndex: Int,
        role: String,
        content: String,
        thinking: String = "",
        attachmentsJson: String = "[]",
        createdAt: Int64,
        tokensPerSecond: Double? = nil,
        evalCount: Int? = nil,
        promptEvalCount: Int? = nil,
        totalDurationMs: Int64? = nil,
        isError: Bool = false
    ) {
        self.id = id
        self.orderIndex = orderIndex
        self.role = role
        self.content = content
        self.thinking = thinking
        self.attachmentsJson = attachmentsJson
        self.createdAt = createdAt
        self.tokensPerSecond = tokensPerSecond
        self.evalCount = evalCount
        self.promptEvalCount = promptEvalCount
        self.totalDurationMs = totalDurationMs
        self.isError = isError
    }
}

public struct ExportedChat: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var modelName: String
    public var personaId: String?
    public var systemPromptOverride: String?
    public var numCtx: Int
    public var temperature: Double
    public var keepAlive: String
    public var thinkingEnabled: Bool
    public var isPinned: Bool
    public var createdAt: Int64
    public var updatedAt: Int64
    public var messages: [ExportedMessage]

    public init(
        id: String,
        title: String,
        modelName: String,
        personaId: String? = nil,
        systemPromptOverride: String? = nil,
        numCtx: Int,
        temperature: Double,
        keepAlive: String = "5m",
        thinkingEnabled: Bool = true,
        isPinned: Bool,
        createdAt: Int64,
        updatedAt: Int64,
        messages: [ExportedMessage]
    ) {
        self.id = id
        self.title = title
        self.modelName = modelName
        self.personaId = personaId
        self.systemPromptOverride = systemPromptOverride
        self.numCtx = numCtx
        self.temperature = temperature
        self.keepAlive = keepAlive
        self.thinkingEnabled = thinkingEnabled
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
    }
}

public struct ExportedPersona: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var description: String
    public var systemPrompt: String
    public var defaultTemperature: Double?

    public init(
        id: String,
        name: String,
        description: String,
        systemPrompt: String,
        defaultTemperature: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.systemPrompt = systemPrompt
        self.defaultTemperature = defaultTemperature
    }
}

public struct FullAppBackup: Codable, Equatable, Sendable {
    public var exportedAtEpochMs: Int64
    public var version: Int
    public var chats: [ExportedChat]
    public var customPersonas: [ExportedPersona]

    public init(
        exportedAtEpochMs: Int64,
        version: Int = 1,
        chats: [ExportedChat],
        customPersonas: [ExportedPersona] = []
    ) {
        self.exportedAtEpochMs = exportedAtEpochMs
        self.version = version
        self.chats = chats
        self.customPersonas = customPersonas
    }
}
