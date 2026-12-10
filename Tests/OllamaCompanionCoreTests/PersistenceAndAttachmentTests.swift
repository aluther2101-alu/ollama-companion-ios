import Foundation
import OllamaCompanionCore
import XCTest

final class PersistenceAndAttachmentTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ollama_ios_tests_\(UUID().uuidString.lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    func testDomainModelsNormalizationAndCloudRelayDetection() {
        let profile = ServerProfile(name: "LAN", baseUrl: "  http://192.168.1.50:11434/// ")
        XCTAssertEqual(profile.normalizedBaseUrl, "http://192.168.1.50:11434")

        let cloudModel = ModelInfo(name: "deepseek-v3:cloud")
        let localModel = ModelInfo(name: "qwen3:8b")
        XCTAssertTrue(cloudModel.isCloudRelay)
        XCTAssertFalse(localModel.isCloudRelay)
        XCTAssertEqual(DefaultPersonas.all().count, 5)
    }

    func testSQLiteUpsertPreservesCascadeLinkedMessagesAndFtsSearch() throws {
        let dbPath = tempDir.appendingPathComponent("test.sqlite3").path
        let db = try SQLiteDatabase(databasePath: dbPath)

        var chat = ChatEntity(
            title: "Erster Titel",
            serverProfileId: "p1",
            modelName: "qwen3:8b",
            personaId: "builtin_assistant",
            systemPromptOverride: "Antworte knapp."
        )
        try db.upsertChat(chat)

        let msg0 = MessageEntity(
            chatId: chat.id,
            orderIndex: 0,
            role: "user",
            content: "Wie konfiguriere ich BSI Grundschutz auf iOS?"
        )
        let msg1 = MessageEntity(
            chatId: chat.id,
            orderIndex: 1,
            role: "assistant",
            content: "Nutze Keychain und Modern TLS.",
            thinking: "Prüfe Baustein APP.1.4",
            tokensPerSecond: 42.5,
            evalCount: 20,
            promptEvalCount: 15,
            totalDurationMs: 500
        )
        try db.upsertMessageWithFts(msg0)
        try db.upsertMessageWithFts(msg1)

        // ADR-01 Regressionstest: Upsert auf `chats` darf verknüpfte `messages` NICHT per ON DELETE CASCADE löschen
        chat.title = "Aktualisierter Behörden-Chat"
        chat.numCtx = 16384
        try db.upsertChat(chat)

        let remainingMessages = try db.fetchMessages(forChatId: chat.id)
        XCTAssertEqual(remainingMessages.count, 2)
        XCTAssertEqual(remainingMessages[1].tokensPerSecond, 42.5)
        XCTAssertEqual(try db.nextOrderIndex(forChatId: chat.id), 2)

        // FTS5 Suche auf Content und Thinking
        let foundByContent = try db.searchChats(query: "Keychain")
        XCTAssertEqual(foundByContent.map(\.id), [chat.id])

        let foundByThinking = try db.searchChats(query: "APP 1 4")
        XCTAssertEqual(foundByThinking.map(\.id), [chat.id])

        let allFromBlankQuery = try db.searchChats(query: "   ")
        XCTAssertEqual(allFromBlankQuery.count, 1)

        // Pinning, Title Update, Touch & Truncation
        try db.setChatPinned(chatId: chat.id, pinned: true)
        try db.updateChatTitle(chatId: chat.id, title: "Gepinnter Titel")
        try db.touchChat(chatId: chat.id)
        XCTAssertEqual(try db.fetchChat(byId: chat.id)?.isPinned, true)
        XCTAssertEqual(try db.fetchChat(byId: chat.id)?.title, "Gepinnter Titel")

        try db.truncateMessages(chatId: chat.id, fromOrderIndex: 1)
        XCTAssertEqual(try db.fetchMessages(forChatId: chat.id).count, 1)
        XCTAssertTrue(try db.searchChats(query: "Keychain").isEmpty)

        // Physisches Löschen entfernt Chat, Messages und FTS-Einträge
        try db.deleteChat(byId: chat.id)
        XCTAssertNil(try db.fetchChat(byId: chat.id))
        XCTAssertTrue(try db.fetchMessages(forChatId: chat.id).isEmpty)
        XCTAssertTrue(try db.searchChats(query: "Grundschutz").isEmpty)
    }

    func testPersonasAndExpiredChatsQueries() throws {
        let db = try SQLiteDatabase(databasePath: tempDir.appendingPathComponent("personas.sqlite3").path)
        try db.insertPersonasIgnore(DefaultPersonas.all())
        XCTAssertEqual(try db.fetchAllPersonas().count, 5)

        // Built-in Persona darf nicht durch deleteCustomPersona gelöscht werden
        try db.deleteCustomPersona(byId: "builtin_assistant")
        XCTAssertNotNil(try db.fetchPersona(byId: "builtin_assistant"))

        var custom = PersonaEntity(
            name: "Fachprüfer",
            description: "Prüft Vermerke",
            systemPrompt: "Prüfe sachlich.",
            defaultTemperature: 0.25,
            isBuiltIn: false
        )
        try db.upsertPersona(custom)
        custom.description = "Prüft Aktenvermerke"
        try db.upsertPersona(custom)
        XCTAssertEqual(try db.fetchPersona(byId: custom.id)?.description, "Prüft Aktenvermerke")

        try db.deleteCustomPersona(byId: custom.id)
        XCTAssertNil(try db.fetchPersona(byId: custom.id))

        let oldUnpinned = ChatEntity(title: "Alt", modelName: "m", isPinned: false, createdAt: 1000, updatedAt: 1000)
        let oldPinned = ChatEntity(title: "Alt Gepinnt", modelName: "m", isPinned: true, createdAt: 1000, updatedAt: 1000)
        try db.upsertChat(oldUnpinned)
        try db.upsertChat(oldPinned)

        let expired = try db.fetchExpiredUnpinnedChats(cutoffEpochMs: 5000)
        XCTAssertEqual(expired.map(\.id), [oldUnpinned.id])

        try db.deleteAllChats()
        XCTAssertTrue(try db.fetchAllChats().isEmpty)
    }

    func testAttachmentStorageOffloadingBoundedReadsAndPathTraversalSafety() throws {
        let appData = tempDir.appendingPathComponent("appdata", isDirectory: true)
        let cache = tempDir.appendingPathComponent("cache", isDirectory: true)
        let storage = AttachmentStorageManager(appDataRootURL: appData, cacheRootURL: cache)

        let sampleString = String(repeating: "abcdefghij", count: 500)
        XCTAssertEqual(BoundedTextReader.readUpTo(sampleString, maxChars: 1234).count, 1234)
        XCTAssertEqual(BoundedTextReader.readUpTo("", maxChars: 10), "")

        let sampleFile = tempDir.appendingPathComponent("sample.txt")
        try Data(sampleString.utf8).write(to: sampleFile)
        let boundedFromFile = try BoundedTextReader.readFileUpTo(url: sampleFile, maxBytes: 2048, maxChars: 500)
        XCTAssertEqual(boundedFromFile.count, 500)

        let pendingImgURL = try storage.writePendingImagePreview(jpegData: Data([0xFF, 0xD8, 0xFF, 0xD9]))
        let largeText = String(repeating: "Verwaltungsakt ", count: 3000) // > 32.000 Zeichen

        let rawAttachments = [
            AttachmentPayload(
                name: "scan.jpg",
                mimeType: "image/jpeg",
                kind: .image,
                base64Image: Data([1, 2, 3, 4]).base64EncodedString(),
                localPreviewPath: pendingImgURL.path
            ),
            AttachmentPayload(
                name: "grosses_handbuch.pdf",
                mimeType: "application/pdf",
                kind: .pdfText,
                extractedText: largeText
            )
        ]

        let promoted = storage.promoteForPersistentChat(rawAttachments)
        XCTAssertNil(promoted[0].base64Image)
        XCTAssertNotNil(promoted[0].localPreviewPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pendingImgURL.path))
        XCTAssertNotNil(storage.resolveBase64Image(for: promoted[0]))

        // ADR-02: Großer Text wurde aus SQLite ausgelagert
        XCTAssertNil(promoted[1].extractedText)
        XCTAssertNotNil(promoted[1].localTextPath)
        XCTAssertGreaterThan(promoted[1].estimatedTokens, 1000)
        XCTAssertEqual(storage.resolveText(for: promoted[1]), largeText)

        // Unverwaltete externe Datei darf durch deleteAttachmentFiles NICHT gelöscht werden
        let externalProtectedFile = tempDir.appendingPathComponent("outside.txt")
        try Data("darf-nicht-geloescht-werden".utf8).write(to: externalProtectedFile)
        let maliciousPayload = AttachmentPayload(
            name: "outside",
            mimeType: "text/plain",
            kind: .textFile,
            localTextPath: externalProtectedFile.path
        )
        storage.deleteAttachmentFiles([maliciousPayload])
        XCTAssertTrue(FileManager.default.fileExists(atPath: externalProtectedFile.path))

        // Verwaltete Dateien werden physisch gelöscht
        storage.deleteAttachmentFiles(promoted)
        XCTAssertNil(storage.resolveText(for: promoted[1]))

        // Cache-Bereinigung
        let oldExport = storage.exportsCacheDirectory.appendingPathComponent("old.md")
        try Data("alt".utf8).write(to: oldExport)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-72_000)],
            ofItemAtPath: oldExport.path
        )
        storage.cleanupTransientCaches(maxAgeSeconds: 3600)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldExport.path))
    }

    func testPreferencesAndSecretStoreIsolation() throws {
        let secrets = InMemorySecretStore()
        let prefsDir = tempDir.appendingPathComponent("prefs", isDirectory: true)
        let store = AppPreferencesStore(storageDirectoryURL: prefsDir, secretStore: secrets)

        let syntheticCredential = "fixture-\(UUID().uuidString.lowercased())"
        let secureProfile = ServerProfile(
            name: "Behörden-Proxy",
            baseUrl: "https://ollama.behoerde.intern",
            authType: .bearer
        )
        try store.saveProfile(secureProfile, plainSecretInput: syntheticCredential)
        store.setActiveProfile(id: secureProfile.id)
        store.updateSettings {
            $0.enforceHttpsOnly = true
            $0.retentionDays = 30
            $0.themeMode = .amoled
        }

        XCTAssertEqual(store.readSecret(for: secureProfile), syntheticCredential)
        XCTAssertTrue(store.currentHttpsOnlyFlag)

        // Prüfe physisch auf der Festplatte, dass `preferences.json` KEIN Klartext-Geheimnis enthält
        let rawJsonOnDisk = try String(contentsOf: prefsDir.appendingPathComponent("preferences.json"), encoding: .utf8)
        XCTAssertFalse(rawJsonOnDisk.contains(syntheticCredential))

        // Reload aus Datei
        let reloaded = AppPreferencesStore(storageDirectoryURL: prefsDir, secretStore: secrets)
        XCTAssertEqual(reloaded.activeProfile().id, secureProfile.id)
        XCTAssertTrue(reloaded.activeProfile().hasStoredSecret)
        XCTAssertEqual(reloaded.currentSettings.retentionDays, 30)
        XCTAssertEqual(reloaded.currentSettings.themeMode, .amoled)

        reloaded.deleteProfile(id: secureProfile.id)
        XCTAssertEqual(secrets.readSecret(forProfileId: secureProfile.id), "")
    }
}
