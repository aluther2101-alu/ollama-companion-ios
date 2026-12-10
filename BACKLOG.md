# Product Backlog & Sprints (Behörden-Standard – iOS)

Dieses Backlog dokumentiert die abgeschlossene Umsetzung von **Ollama Companion (iOS)** in atomaren 15-Minuten-Micro-Sprints gemäß `PRD.md`, `Context.md` und `GEMINI.md`.

---

## 📋 Definition of Done (DoD) - Regulatorisch Konform
Ein Sprint oder Ticket gilt **nur dann** als erfolgreich abgeschlossen ("Done"), wenn folgende Kriterien nachweislich erfüllt sind:

### 1. Codequalität & Tests (Allgemein)
- [x] Alle Unit- und Integrations-Tests (`swift test` – 16 Tests inkl. SQLite Upsert/Cascade, FTS5, SHA-256/TOFU, SSRF/Redirects, Streaming, Think-400-Fallback, WCAG-Kontrast & Cross-Platform-Backup) laufen im Container fehlerfrei durch.
- [x] Swift-6-Compiler (Strict Concurrency), SwiftLint (`--strict`, 0 Befunde über 25 Dateien), iOS-AST-Syntaxcheck (`swiftc -parse` über alle 10 SwiftUI-/Plattform-Dateien) und Xcode-Projektgenerierung melden keinerlei Fehler.
- [x] Das Coverage-Gate (`llvm-cov` `>= 80 %` für `OllamaCompanionCore`) ist mit **87,03 %** (`4162 / 4782` Zeilen) erfüllt.
- [x] `Context.md` und `BACKLOG.md` sind aktualisiert.

### 2. IT-Sicherheit (BSI IT-Grundschutz)
- [x] Keine Passwörter, API-Keys oder Zertifikate im Quellcode (`gitleaks` in Pre-Commit, Container & CI integriert – 0 Befunde); Secrets liegen ausschließlich in der iOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
- [x] Strikte Eingabe-, URL- und Stream-Validierung (parametrisierte `sqlite3_bind_*`-Statements, kein `INSERT OR REPLACE`, SSRF-/Redirect-Schutz inkl. IPv4-mapped-IPv6, `BoundedTextReader.readUpTo`).
- [x] HTTPS nutzt Modern-TLS + zeitkonstantes SHA-256-TOFU-Pinning (`SecTrust`); vor Klartext-Auth über `http://` wird gewarnt bzw. bei aktivem HTTPS-Zwang blockiert.

### 3. Datenschutz (DSGVO Art. 25)
- [x] Ausschließliche Verwendung von UUIDv4-Schlüsseln, `isExcludedFromBackup = true`, `PrivacyInfo.xcprivacy` (`NSPrivacyTracking = false`), kein PII-Logging.
- [x] `SensitivePasteboard` (`.localOnly` + `120 s` TTL), On-Device-STT-Präferenz (`requiresOnDeviceRecognition = true`) und `:cloud`-Modell-Transparenz aktiv.
- [x] Physisches Löschen (`PRAGMA secure_delete = ON` + SQLite `DELETE` + FTS5 + Dateianhänge) inkl. automatischer Cache- und TTL-Aufbewahrungsbereinigung (7/30/90 Tage + Komplettlöschung).

### 4. Barrierefreiheit (BITV 2.0 / WCAG 2.2 AA) & Usability (ISO 9241-110)
- [x] Alle interaktiven Elemente erfüllen die Mindestzielgröße (`>= 48x48 pt` via `.accessibleMinTouchTarget()`) und Mindestkontraste (`>= 4,5:1`, mathematisch im Unit-Test verifiziert).
- [x] VoiceOver-Semantik (`.isHeader`, `.isButton`, `.isSelected`, `accessibilityValue`, `accessibilityHint`, deutsche LaTeX-Formelansage, Statusansagen) ist vollständig.
- [x] Destruktive Löschaktionen sind durch Bestätigungsdialoge (`.destructive`) abgesichert; Formulare bieten Inline-Validierung und Hardware-Tastaturkürzel (`Cmd+Return`, `Esc`).

---

## 🚀 Sprint-Board (Behörden-Backlog)

### 🔴 Backlog (Optionale künftige Ausbaustufen)
- [ ] **Sprint I.8 *(Optionaler Ausbau)*:** SQLCipher-Vollverschlüsselung der lokalen SQLite-Datenbank zusätzlich zur iOS Hardware-Data-Protection (`NSFileProtectionComplete`) für VS-NfD-Mandanten.

### 🟡 In Progress (Aktueller 15-Minuten Micro-Sprint)
- *(Keine offenen Pflichtaufgaben – Initialer Entwicklungs- & Compliance-Zyklus abgeschlossen)*

### 🟢 Done (Erfolgreich abgenommen nach DoD)
- [x] **Sprint I.1:** Governance-Dokumente (`PRD.md`, `Context.md`, `GEMINI.md`, `.cursorrules`, `BACKLOG.md`), Swift-6-Package (`Package.swift`, `CSQLite3`), `.swiftlint.yml` & Linux-Container-Umgebung (`docker/Dockerfile`, `scripts/build-in-container.sh`) aufgebaut.
- [x] **Sprint I.2:** Datenmodell (UUIDv4), `SQLiteDatabase` (`ON CONFLICT DO UPDATE` + FTS5 + `PRAGMA secure_delete = ON` + Physisches Löschen + TTL) & `AttachmentStorageManager` (`> 32.000` Zeichen Dateiauslagerung + `BoundedTextReader`) implementiert.
- [x] **Sprint I.3:** Sicherheitswächter (`TofuFingerprintValidator`, `UrlPolicyValidator`, `SSRFGuard` + `WebPageTextExtractor`), `ThinkingTagStreamAccumulator` & `OllamaApiClient` (REST, NDJSON-Streaming, HTTP-400-`think`-Fallback, VRAM-Unload, Auto-Titel) umgesetzt.
- [x] **Sprint I.4:** `ChatStreamOrchestrator` (Persistent & RAM-Inkognito, Edit/Regenerate), `TokenEstimator`, Formatierer (`RichMarkdownParser`, WCAG-AA `CodeSyntaxHighlighter`, `LatexFormulaParser` + VoiceOver-Text, `SpeechMarkdownSanitizer`) & Android-kompatibler `ChatExporter` fertiggestellt.
- [x] **Sprint I.5:** Native iOS-17-Plattformadapter (`KeychainSecretStore`, `URLSessionTofuTransport`, `IOSAttachmentImporter` mit `PDFKit` & Scan-Rendering, `SensitivePasteboard`, `IOSSpeechController`, `BiometricLockController` + App-Switcher-Sichtschutz) implementiert.
- [x] **Sprint I.6:** Barrierefreie SwiftUI-Oberfläche (`ChatWorkspaceView`, `ChatSidebarView`, `MessageCardView`, `RichMarkdownView`, `LatexMathView`, `ModelAndPersonaSheet`, `ServerProfilesSheet`, `SettingsSheet`) erstellt.
- [x] **Sprint I.7:** `project.yml`, `OllamaCompanion.xcodeproj`-Generator, `Info.plist`, `PrivacyInfo.xcprivacy`, GitHub-Actions-Pipeline (`build-ios.yml`), `README.md` & grüne Container-Verifikation (16 Tests, **87,03 %** Coverage, 0 SwiftLint-/Gitleaks-Befunde) abgeschlossen.
