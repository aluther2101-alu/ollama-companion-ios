import Foundation
import OllamaCompanionCore
import XCTest

final class OrchestratorFormattingAndExportTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ollama_ios_orch_\(UUID().uuidString.lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    func testTokenEstimatorWarnsAndIncludesOffloadedHistoricalAttachments() throws {
        let offloadedPdf = AttachmentPayload(
            name: "architektur.pdf",
            mimeType: "application/pdf",
            kind: .pdfText,
            extractedText: nil,
            localTextPath: "/tmp/txt_1.txt",
            estimatedTokens: 7500
        )
        let encodedAtt = String(data: try JSONEncoder().encode([offloadedPdf]), encoding: .utf8) ?? "[]"
        let history = [
            MessageEntity(chatId: "c1", orderIndex: 0, role: "user", content: "Analysiere das PDF.", attachmentsJson: encodedAtt),
            MessageEntity(chatId: "c1", orderIndex: 1, role: "assistant", content: String(repeating: "Fehler ", count: 5000), isError: true)
        ]

        let assessment = TokenEstimator.assess(
            systemPrompt: "System",
            history: history,
            draftText: "Welche Risiken stehen auf Seite 3?",
            pendingAttachments: [],
            configuredNumCtx: 8192
        )

        XCTAssertTrue(assessment.isWarning)
        XCTAssertEqual(assessment.recommendedNumCtx, 16384)
    }

    func testCodeSyntaxHighlighterMeetsWcag22AaContrastMinimum() {
        let allKinds: [SyntaxTokenKind] = [.plain, .comment, .string, .annotation, .number, .keyword]
        for kind in allKinds {
            let darkColor = CodeSyntaxHighlighter.paletteColor(for: kind, darkTheme: true)
            let darkContrast = darkColor.contrastRatio(against: CodeSyntaxHighlighter.darkSurfaceBackground)
            XCTAssertGreaterThanOrEqual(
                darkContrast,
                4.5,
                "Dark theme color for \(kind) failed WCAG AA (got \(darkContrast))"
            )

            let lightColor = CodeSyntaxHighlighter.paletteColor(for: kind, darkTheme: false)
            let lightContrast = lightColor.contrastRatio(against: CodeSyntaxHighlighter.lightSurfaceBackground)
            XCTAssertGreaterThanOrEqual(
                lightContrast,
                4.5,
                "Light theme color for \(kind) failed WCAG AA (got \(lightContrast))"
            )
        }

        let sample = """
        // Kommentar
        @MainActor
        func demo(x: Int = 42) -> String { return "ok" }
        """
        let spans = CodeSyntaxHighlighter.highlight(sample, darkTheme: true)
        XCTAssertEqual(spans.map(\.text).joined(), sample)
        XCTAssertTrue(spans.contains(where: { $0.kind == .comment }))
        XCTAssertTrue(spans.contains(where: { $0.kind == .annotation }))
        XCTAssertTrue(spans.contains(where: { $0.kind == .keyword }))
        XCTAssertTrue(spans.contains(where: { $0.kind == .number }))
        XCTAssertTrue(spans.contains(where: { $0.kind == .string }))
    }

    func testLatexParserVoiceOverSummaryMarkdownBlocksAndSpeechSanitizer() {
        let fracAst = LatexFormulaParser.parse(#"\frac{a^2 + b_1}{\sqrt[3]{c}}"#)
        if case .fraction(_, let denominator) = fracAst {
            if case .radical(let degree, _) = denominator {
                XCTAssertNotNil(degree)
            } else {
                XCTFail("Expected radical denominator")
            }
        } else {
            XCTFail("Expected fraction AST")
        }

        let spokenFrac = LatexFormulaParser.describeForVoiceOver(fracAst)
        XCTAssertTrue(spokenFrac.contains("Bruch aus Zähler"))
        XCTAssertTrue(spokenFrac.contains("Wurzel"))

        let matrixAst = LatexFormulaParser.parse(#"\begin{pmatrix} 1 & 0 \\ 0 & 1 \end{pmatrix}"#)
        let spokenMatrix = LatexFormulaParser.describeForVoiceOver(matrixAst)
        XCTAssertTrue(spokenMatrix.contains("2 mal 2 Matrix"))

        let sumAst = LatexFormulaParser.parse(#"\sum_{i=1}^{n} \left( \overline{x}_i + \hat{y} + \mathbf{v} \right)"#)
        let spokenSum = LatexFormulaParser.describeForVoiceOver(sumAst)
        XCTAssertTrue(spokenSum.contains("Summe von"))
        XCTAssertTrue(spokenSum.contains("quer"))

        let markdownSample = """
        # Überschrift 1

        Ein Absatz mit Inline-Formel $E = m c^2$ und **Fettdruck**.

        ```swift
        let x = 1
        ```

        $$
        \\frac{1}{2}
        $$

        > Zitatzeile

        - Punkt A
        - Punkt B

        1. Schritt 1
        2. Schritt 2

        | Spalte A | Spalte B |
        | --- | --- |
        | Wert 1 | Wert 2 |

        ---
        """
        let blocks = RichMarkdownParser.parseBlocks(markdownSample)
        XCTAssertTrue(blocks.contains(where: { if case .heading(1, _) = $0 { return true } else { return false } }))
        XCTAssertTrue(blocks.contains(where: { if case .codeBlock("swift", _) = $0 { return true } else { return false } }))
        XCTAssertTrue(blocks.contains(where: { if case .mathBlock = $0 { return true } else { return false } }))
        XCTAssertTrue(blocks.contains(where: { if case .table = $0 { return true } else { return false } }))
        XCTAssertTrue(blocks.contains(where: { if case .blockquote = $0 { return true } else { return false } }))
        XCTAssertTrue(blocks.contains(where: { if case .bulletList = $0 { return true } else { return false } }))
        XCTAssertTrue(blocks.contains(where: { if case .orderedList = $0 { return true } else { return false } }))

        let sanitizedSpeech = SpeechMarkdownSanitizer.sanitizeForSpeech(
            "Hallo **Welt**!\n```swift\nlet counter = 1\n```\nSiehe [Leitfaden](https://example.org)."
        )
        XCTAssertFalse(sanitizedSpeech.contains("**"))
        XCTAssertFalse(sanitizedSpeech.contains("let counter"))
        XCTAssertTrue(sanitizedSpeech.contains("Codeabschnitt"))
        XCTAssertTrue(sanitizedSpeech.contains("Leitfaden"))
    }

    func testChatStreamOrchestratorPersistentIncognitoEditRegenerateAndPurge() async throws {
        let db = try SQLiteDatabase(databasePath: tempDir.appendingPathComponent("orch.sqlite3").path)
        try db.insertPersonasIgnore(DefaultPersonas.all())
        let storage = AttachmentStorageManager(
            appDataRootURL: tempDir.appendingPathComponent("data"),
            cacheRootURL: tempDir.appendingPathComponent("cache")
        )

        let transport = MockHTTPTransport()
        transport.sendHandler = { req, _ in
            if req.url.path == "/api/chat" {
                return HTTPResponseData(
                    statusCode: 200,
                    body: Data(#"{"message":{"role":"assistant","content":"Automatischer Kurztitel"},"done":true}"#.utf8)
                )
            }
            return HTTPResponseData(statusCode: 200)
        }
        transport.streamHandler = { _, _ in
            [
                #"{"model":"qwen3:8b","message":{"role":"assistant","content":"Antwort ","thinking":"Denke..."},"done":false}"#,
                #"{"model":"qwen3:8b","message":{"role":"assistant","content":"fertig."},"done":true,"eval_count":10,"eval_duration":500000000}"#
            ]
        }

        let client = OllamaApiClient(transport: transport, secretProvider: { _ in "" })
        let orchestrator = ChatStreamOrchestrator(database: db, apiClient: client, attachmentStorage: storage)
        let profile = ServerProfile.defaultLocalProfile()

        // 1. Inkognito-Modus darf KEINE Zeilen in SQLite schreiben (DSGVO Art. 25)
        let incogId = try await orchestrator.sendUserMessage(
            existingChatId: nil,
            isIncognito: true,
            profile: profile,
            modelName: "qwen3:8b",
            modelSupportsThinking: true,
            userText: "Vertrauliche Inkognito-Frage",
            attachments: [],
            personaId: "builtin_assistant",
            systemPromptOverride: nil,
            numCtx: 8192,
            temperature: 0.7,
            keepAlive: "5m",
            thinkingEnabled: true,
            awaitCompletion: true
        )
        XCTAssertTrue(incogId.hasPrefix("incognito-"))
        XCTAssertEqual(orchestrator.incognitoSession.messages.count, 2)
        XCTAssertTrue(try db.fetchAllChats().isEmpty)

        orchestrator.resetIncognitoSession(defaultModel: "qwen3:8b", profile: profile)
        XCTAssertTrue(orchestrator.incognitoSession.messages.isEmpty)

        // 2. Persistenter Chat inkl. Text-Anhang, Auto-Titel, Edit & Regenerate
        let docAttachment = AttachmentPayload(
            name: "notiz.txt",
            mimeType: "text/plain",
            kind: .textFile,
            extractedText: "Wichtiger Fachkontext"
        )
        let chatId = try await orchestrator.sendUserMessage(
            existingChatId: nil,
            isIncognito: false,
            profile: profile,
            modelName: "qwen3:8b",
            modelSupportsThinking: true,
            userText: "Bitte fasse den angehängten Vermerk präzise zusammen.",
            attachments: [docAttachment],
            personaId: "builtin_summarizer",
            systemPromptOverride: nil,
            numCtx: 8192,
            temperature: 0.3,
            keepAlive: "5m",
            thinkingEnabled: true,
            awaitCompletion: true
        )

        let persistedMessages = try db.fetchMessages(forChatId: chatId)
        XCTAssertEqual(persistedMessages.count, 2)
        XCTAssertEqual(persistedMessages[1].content, "Antwort fertig.")
        XCTAssertEqual(try db.fetchChat(byId: chatId)?.title, "Automatischer Kurztitel")

        try await orchestrator.editUserMessageAndRegenerate(
            targetMessage: persistedMessages[0],
            newText: "Überarbeitete Frage",
            isIncognito: false,
            profile: profile,
            modelSupportsThinking: true,
            awaitCompletion: true
        )
        let afterEdit = try db.fetchMessages(forChatId: chatId)
        XCTAssertEqual(afterEdit.count, 2)
        XCTAssertEqual(afterEdit[0].content, "Überarbeitete Frage")

        try await orchestrator.regenerateAssistantResponse(
            assistantMessage: afterEdit[1],
            isIncognito: false,
            profile: profile,
            modelSupportsThinking: true,
            awaitCompletion: true
        )
        XCTAssertEqual(try db.fetchMessages(forChatId: chatId).count, 2)

        // TTL-Purge & Vollständige Löschung
        let futureNow = ChatEntity.nowEpochMs() + 10 * 24 * 60 * 60 * 1000
        let purgedCount = try orchestrator.purgeExpiredChats(retentionDays: 7, nowEpochMs: futureNow)
        XCTAssertEqual(purgedCount, 1)
        XCTAssertTrue(try db.fetchAllChats().isEmpty)
    }

    func testPortableMarkdownAndCrossPlatformJsonBackupRoundTrip() throws {
        let sourceDb = try SQLiteDatabase(databasePath: tempDir.appendingPathComponent("src.sqlite3").path)
        let sourceStorage = AttachmentStorageManager(
            appDataRootURL: tempDir.appendingPathComponent("src_data"),
            cacheRootURL: tempDir.appendingPathComponent("src_cache")
        )
        let sourceExporter = ChatExporter(database: sourceDb, attachmentStorage: sourceStorage)

        let customPersona = PersonaEntity(
            id: UUID().uuidString.lowercased(),
            name: "Rechtsprüfer",
            description: "Prüft DSGVO-Konformität",
            systemPrompt: "Prüfe nach Art. 25 DSGVO.",
            defaultTemperature: 0.2,
            isBuiltIn: false
        )
        try sourceDb.upsertPersona(customPersona)

        let chat = ChatEntity(
            title: "Export-Test",
            modelName: "qwen3:14b",
            personaId: customPersona.id,
            systemPromptOverride: "Systemhinweis"
        )
        try sourceDb.upsertChat(chat)

        let bigText = String(repeating: "Dokumentabschnitt ", count: 2500) // > 32.000 Zeichen
        let promoted = sourceStorage.promoteForPersistentChat([
            AttachmentPayload(name: "anlage.txt", mimeType: "text/plain", kind: .textFile, extractedText: bigText)
        ])
        let attJson = String(data: try JSONEncoder().encode(promoted), encoding: .utf8) ?? "[]"

        try sourceDb.upsertMessageWithFts(
            MessageEntity(chatId: chat.id, orderIndex: 0, role: "user", content: "Prüfe Anlage", attachmentsJson: attJson)
        )
        try sourceDb.upsertMessageWithFts(
            MessageEntity(
                chatId: chat.id,
                orderIndex: 1,
                role: "assistant",
                content: "Alles konform.",
                thinking: "Prüfe Paragraphen",
                tokensPerSecond: 33.4
            )
        )

        let md = try sourceExporter.formatChatAsMarkdown(chatId: chat.id)
        XCTAssertTrue(md.contains("# Export-Test"))
        XCTAssertTrue(md.contains("<summary>Gedankengang (Thinking)</summary>"))
        XCTAssertTrue(md.contains("Alles konform."))
        XCTAssertNotNil(try sourceExporter.writeMarkdownExportFile(chatId: chat.id))

        let backupFileURL = try sourceExporter.writeJsonBackupExportFile()
        let backupData = try Data(contentsOf: backupFileURL)

        // Import in frische Zieldatenbank (simuliert Android <-> iOS Transfer)
        let destDb = try SQLiteDatabase(databasePath: tempDir.appendingPathComponent("dst.sqlite3").path)
        let destStorage = AttachmentStorageManager(
            appDataRootURL: tempDir.appendingPathComponent("dst_data"),
            cacheRootURL: tempDir.appendingPathComponent("dst_cache")
        )
        let destExporter = ChatExporter(database: destDb, attachmentStorage: destStorage)

        let importedCount = try destExporter.importJsonBackup(from: backupData)
        XCTAssertEqual(importedCount, 1)
        XCTAssertNotNil(try destDb.fetchPersona(byId: customPersona.id))

        let importedMsgs = try destDb.fetchMessages(forChatId: chat.id)
        XCTAssertEqual(importedMsgs.count, 2)
        let restoredAttachments = try JSONDecoder().decode(
            [AttachmentPayload].self,
            from: Data(importedMsgs[0].attachmentsJson.utf8)
        )
        // Großer Anhang muss beim Import automatisch wieder auf das Dateisystem ausgelagert worden sein (ADR-02)
        XCTAssertNil(restoredAttachments[0].extractedText)
        XCTAssertNotNil(restoredAttachments[0].localTextPath)
        XCTAssertEqual(destStorage.resolveText(for: restoredAttachments[0]), bigText)
    }
}
