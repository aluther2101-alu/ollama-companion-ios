# Context.md – Single Source of Truth (Architektur & Systemkontext)

## 1. Systemübersicht
**Ollama Companion (iOS)** (`de.localai.ollamacompanion.ios`) ist eine native iOS-/iPadOS-Anwendung (ab iOS 17.0) in modularer MVVM-/Clean-Architecture zur sicheren, barrierefreien Nutzung selbstgehosteter Ollama-Sprachmodelle nach Behörden-Standard.

## 2. Modul- & Schichtenmodell
Zur Ermöglichung einer vollwertigen **Container-Entwicklungsumgebung unter Linux** bei gleichzeitig 100 % nativer iOS-Integration ist die Anwendung in zwei klar getrennte Targets gegliedert:

- **Kernmodul `OllamaCompanionCore` (`Sources/OllamaCompanionCore/` – plattformunabhängiges Swift 6)**:
  - `Models/`: UUIDv4-basierte Domänen- und Datenbankmodelle (`ServerProfile`, `AppSettings`, `AttachmentPayload`, `ModelInfo`, `ChatEntity`, `MessageEntity`, `PersonaEntity`, `DefaultPersonas`, Android-kompatible `FullAppBackup`-DTOs).
  - `Persistence/SQLiteDatabase.swift`: Direkte Anbindung an `libsqlite3` (`import SQLite3` auf iOS, `import CSQLite3` im Linux-Container) mit FTS5-Volltextindex (`messages_fts`), parametrisierten Prepared Statements und striktem `INSERT ... ON CONFLICT(id) DO UPDATE` statt `INSERT OR REPLACE`.
  - `Domain/AttachmentStorageManager.swift`: Begrenztes Einlesen externer Streams (`BoundedTextReader.readUpTo`), Auslagerung von Bildern und großen Texten (`> 32.000` Zeichen) nach `Application Support/OllamaCompanion/attachments/`, Ausschluss aus Cloud-Backups sowie Cache- und TTL-Hygiene.
  - `Security/`: `TofuFingerprintValidator` (FIPS-180-4 SHA-256 + zeitkonstanter Byte-Vergleich), `UrlPolicyValidator` (`enforceHttpsOnly`, Klartext-Auth-Warnung), `SSRFGuard` (IPv4/IPv6/IPv4-mapped-IPv6-Prüfung gegen Loopback, Link-Local, CGNAT, RFC1918 & ULA auf jedem Redirect-Hop).
  - `Network/`: `HTTPTransport`-Abstraktion, `ThinkingTagStreamAccumulator`, `OllamaApiClient` (`/api/tags`, `/api/show`, `/api/chat` NDJSON-Streaming mit automatischem HTTP-400-`think`-Fallback, VRAM-Unload `keep_alive = "0"` und Auto-Titel-Generierung).
  - `Domain/`: `ChatStreamOrchestrator` (persistente SQLite-Chats & RAM-only Inkognito-Modus, Edit & Regenerate samt physischer Dateibereinigung), `WebPageTextExtractor`, `TokenEstimator` und `ChatExporter`.
  - `Formatting/`: WebView-freier Markdown-Block-/Inline-Parser (`RichMarkdownParser`), `CodeSyntaxHighlighter` (mathematisch verifizierter WCAG-2.2-AA-Kontrast `>= 4,5:1`), `LatexFormulaParser` (inkl. deutscher VoiceOver-Formelbeschreibung) und `SpeechMarkdownSanitizer`.

- **App-Target `OllamaCompanionIOS` (`Sources/OllamaCompanionIOS/` – natives iOS 17+ SwiftUI)**:
  - `App/`: `OllamaCompanionApp.swift`, manueller `IOSAppContainer` (Start-Hygiene: Standard-Personas seeden, Caches `> 12h` löschen, DSGVO-TTL anwenden, Auto-TTS koppeln) und `BiometricPrivacyContainerView` (Face ID / Touch ID + App-Switcher-Sichtschutz + verzögerte URL-/Share-Zustellung).
  - `Platform/`:
    - `KeychainSecretStore.swift`: Speichert API-Keys/Passwörter in der iOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
    - `URLSessionTofuTransport.swift`: `URLSessionDataDelegate` mit `SecTrust`-Validierung, SHA-256-Blattzertifikats-Pinning (TOFU) und Modern-TLS.
    - `IOSAttachmentImporter.swift`: Bild-Downsampling (`CGImageSource`, max. `1536 px`), PDF-Textextraktion (`PDFKit`) und Scan-Seiten-Rendering (`CGPDFPage`).
    - `SensitivePasteboard.swift`: `UIPasteboard` mit `.localOnly = true` und `120 s` Ablaufdatum.
    - `SpeechManager.swift`: `SFSpeechRecognizer` (`requiresOnDeviceRecognition = true`) und `AVSpeechSynthesizer`.
  - `UI/`: Adaptives `NavigationSplitView` (`ChatWorkspaceView`, `ChatSidebarView`, `MessageCardsView`, `ComposerBarView`), `RichMarkdownView`, `CodeBlockCardView`, `LatexMathView`, `ModelAndPersonaSheet`, `ServerProfilesSheet` (inkl. TOFU-Zertifikatsdialog) und `SettingsSheet`.

## 3. Wichtige Architekturentscheidungen (ADR-Kurzform)
1. **ADR-01 (`ON CONFLICT(id) DO UPDATE` & `PRAGMA secure_delete = ON`)**: Da `messages.chat_id` per `ON DELETE CASCADE` auf `chats(id)` verweist, würde `INSERT OR REPLACE` in SQLite intern ein `DELETE` + `INSERT` auslösen und sämtliche Nachrichten eines Chats löschen. Alle Mutationen nutzen daher explizite SQLite-Upserts; `PRAGMA secure_delete = ON` überschreibt gelöschte Datenbankseiten physisch mit Nullbytes.
2. **ADR-02 (Dateiauslagerung `> 32.000` Zeichen & Backup-Ausschluss)**: Binärbilder und lange Dokumenttexte werden unter `Application Support/OllamaCompanion/attachments/` mit `NSFileProtectionComplete` und `isExcludedFromBackup = true` abgelegt, um SQLite schlank zu halten und unkontrollierte iCloud-Backups auszuschließen. Auch `preferences.json` liegt ohne Klartext-Geheimnisse in diesem geschützten Verzeichnis, während Secrets in der Hardware-Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`) verbleiben.
3. **ADR-03 (Modulare Swift-6-Container-Verifikation)**: Durch die Kapselung der gesamten Fach-, Sicherheits-, Persistenz- und Parser-Logik in `OllamaCompanionCore` wird jeder Build lokal im Linux-Container (`swift:6.0-noble`) getestet (**87,03 %** Line-Coverage), per SwiftLint (`--strict`, inkl. Custom-SAST-Regeln) und `swiftc -parse` geprüft sowie deterministisch in `OllamaCompanion.xcodeproj` überführt.
