# Ollama Companion (iOS / iPadOS 17+)

Native iOS- & iPadOS-App in **Swift 6 & SwiftUI** nach behördlichem Qualitäts- und Sicherheitsstandard (**BSI IT-Grundschutz**, **DSGVO Art. 25**, **BITV 2.0 / EN 301 549**, **ISO 9241-110**) für die souveräne, datenschutzfreundliche Nutzung lokaler **Ollama-Instanzen** im LAN/WLAN oder über HTTPS-Reverse-Proxys.

Das Projekt wurde nach dem Vorbild der Android-Referenzanwendung entworfen und teilt sich mit ihr ein **100 % kompatibles JSON-Vollbackup-Format (`FullAppBackup` v1)**.

## Funktionsübersicht

- **Server-Profile & Sicherheit (BSI IT-Grundschutz)**:
  - Manuelle Server-Profile für lokales HTTP (`http://192.168.x.x:11434`) und HTTPS inkl. Live-Verbindungstest und optionalem **HTTPS-Zwang** (`enforceHttpsOnly`).
  - Hardware-geschützte Speicherung von **Bearer API-Keys / Basic Auth** in der **iOS Keychain** (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, kein iCloud-Sync).
  - **SHA-256-Zertifikats-Pinning (TOFU)** über `SecTrust` mit zeitkonstantem Fingerabdruck-Vergleich für selbstsignierte interne Zertifikate.
- **Multimodaler Chat**:
  - Fotos (`PhotosPicker` ohne Vollzugriff auf die Fotomediathek, speicherschonend skaliert über `CGImageSource` für Vision-Modelle wie Gemma 3, Qwen-VL, Llama Vision).
  - Text-, Markdown- & Code-Dateien mit begrenztem Stream-Reader (`BoundedTextReader.readUpTo`).
  - PDF-Dokumente mit nativer Text-Extraktion (`PDFKit`) + Seiten-Rendering-Fallback für gescannte PDFs sowie aktiver `num_ctx`-Kontextfenster-Warnung.
  - Explizit nutzergesteuerter Webseiten-Textabruf mit strengem **SSRF- und Redirect-Schutz** (inkl. IPv4-mapped-IPv6-, Loopback-, Link-Local-, CGNAT- und RFC1918-Filter).
  - Diktieren ins Eingabefeld (`SFSpeechRecognizer` mit `requiresOnDeviceRecognition = true` als Privacy by Default) & Vorlesen von Antworten (`AVSpeechSynthesizer`).
- **KI-Steuerung & Formatierung**:
  - Automatische Erkennung von Vision- & Thinking-Modellen (`/api/show`), einklappbarer Gedankengang, 5 mitgelieferte + eigene System-Prompt-Personas, Parameter (`num_ctx`, `temperature`, `keep_alive`), sofortiges VRAM-Entladen (`keep_alive = "0"`) und Tokens/s-Anzeige.
  - WebView-freier SwiftUI-Renderer für Markdown, GFM-Tabellen, WCAG-2.2-AA-geprüftes Code-Syntax-Highlighting (`>= 4,5:1`) und nativer LaTeX-Formel-AST-Renderer inkl. deutscher VoiceOver-Vorlesesemantik.
- **Verlauf, Datenschutz (DSGVO Art. 25) & Barrierefreiheit (BITV 2.0)**:
  - Lokale SQLite3-Datenbank (`PRAGMA secure_delete = ON`, FTS5-Volltextsuche, nicht-destruktives `ON CONFLICT DO UPDATE` gegen `ON DELETE CASCADE`-Datenverlust, Auslagerung großer Anhänge `> 32.000` Zeichen auf das Dateisystem).
  - Deaktiviertes iCloud-/iTunes-Backup (`isExcludedFromBackup = true`), Apple Privacy Manifest (`PrivacyInfo.xcprivacy` ohne Tracking), reiner RAM-Inkognito-Modus, `SensitivePasteboard` (`.localOnly` + `120 s` Ablauf), automatische Löschfristen (7/30/90 Tage) und Face-ID-/Touch-ID-Sperre inkl. App-Umschalter-Sichtschutz.
  - Adaptives `NavigationSplitView` für iPhone & iPad, Mindest-Touchflächen `48x48 pt`, Hardware-Tastaturkürzel (`Cmd+Return`, `Esc`) und Bestätigungsdialoge vor jeder destruktiven Löschaktion.

## Entwicklungsumgebung & Verifikation im Container (Docker / Podman)

Durch die modulare Clean-Architecture (`OllamaCompanionCore` + `OllamaCompanionIOS`) wird die gesamte Anwendung lokal in einem reproduzierbaren **Swift-6-Linux-Container** (`swift:6.0-noble`) ohne lokale Toolchain-Installation geprüft und gebaut:

```bash
./scripts/build-in-container.sh
```

Alternativ explizit mit Podman:

```bash
CONTAINER_ENGINE=podman ./scripts/build-in-container.sh
```

Der Container führt automatisiert alle behördlichen Guardrails aus:
1. **Stage 0 – Secret-Scan (`gitleaks`)**
2. **Stage 1a – SAST & Compliance-Linting (`swiftlint --strict`)** über Core, SwiftUI-Views und Tests (inkl. Verbot von `INSERT OR REPLACE`, Konsolen-PII-Logs und ungeschütztem `UIPasteboard`)
3. **Stage 1b – Native iOS / SwiftUI AST-Syntaxprüfung (`swiftc -parse`)** aller iOS-Quelldateien
4. **Stage 1c – Swift 6 Build & Unit-/Integrationstests (`swift test --enable-code-coverage`)**
5. **Stage 1d – Code-Coverage-Gate (`>= 80 %` auf `OllamaCompanionCore`)** mit JSON-Bericht unter `build/reports/coverage-summary.json`
6. **Stage 2 – Deterministische Generierung von `OllamaCompanion.xcodeproj`** für Xcode 16

## Native Kompilierung & `.ipa`-Erzeugung für iPhone & iPad

> **Technischer Hinweis zu Linux-Containern & Apple-SDK-Lizenz:** Apples proprietäres `iPhoneOS.sdk` (`SwiftUI`, `UIKit`, ARM64-Mach-O-Linker) darf lizenzrechtlich nicht in Linux-Containern verteilt werden. Der lokale Linux-Container verifiziert daher 100 % der Fach-, Datenbank-, Sicherheits- und Parser-Logik inkl. SwiftUI-Syntax und erzeugt `OllamaCompanion.xcodeproj`, während das finale ARM64-`.ipa`-Paket über Xcode (macOS oder GitHub Actions `macos-15`) gelinkt wird.

- **Automatisch per GitHub Actions (`macos-15` Runner):**
  Unter `.github/workflows/build-ios.yml` kompiliert der Job `ios-xcode-build` nach erfolgreichem Linux-Container-Gate automatisch das installierbare ARM64-Paket (`ollama-companion-ios-ipa` → `OllamaCompanion-unsigned.ipa`, installierbar via SideStore / AltStore / Sideloadly oder signierbar per MDM) und hängt es bei `v*`-Tags an ein GitHub Release an.
- **Auf macOS (Xcode 16+):**
  ```bash
  ./scripts/package-ipa-macos.sh
  ```
  Die fertige `.ipa`-Datei liegt danach (analog zum Android-Output-Pfad) unter:
  - `build/outputs/ipa/OllamaCompanion-unsigned.ipa`
