# Product Requirement Document (PRD) - Behörden-Standard

## 1. Projekt-Übersicht & Vision
- **Projektname:** Ollama Companion (iOS / iPadOS)
- **Bundle-Identifier:** `de.localai.ollamacompanion.ios`
- **Fachbereich/Einsatzkontext:** Öffentliche Verwaltung (Dienst-iPhones & Dienst-iPads unter MDM), datenschutzsensible Fachbereiche & souveräne On-Premises-/Homelab-KI-Arbeitsplätze
- **Zielsetzung:** Bereitstellung eines nativen, datenschutzkonformen und barrierefreien iOS-/iPadOS-Clients (Swift 6 & SwiftUI) für lokal oder in einer behördlichen Private Cloud betriebene Ollama-Sprachmodelle – ohne unkontrollierten Datenabfluss an Drittanbieter-Clouds und mit 1:1-Funktions- sowie Backup-Parität zur Android-Referenzanwendung.

---

## 2. Zielgruppen & Personas
- **Externe / Gelegentliche Nutzer (Bürger- & Beratungskontext):** Benötigen eine selbsterklärende, fehlertolerante Oberfläche ohne KI-Fachjargon, klare Datenschutz-Transparenz (Lokal vs. Cloud-Relay) sowie vollständige VoiceOver-, Dynamic-Type- und Sprachunterstützung.
- **Interne Sachbearbeiter & Fachanwender:** Nutzen die App regelmäßig auf Dienst-iPads oder Dienst-iPhones zur Zusammenfassung von Dokumenten (PDF/Text), Übersetzung und Recherche. Benötigen hohe Effizienz (Hardware-Tastaturkürzel `Cmd+Return` / `Esc`, Share-/URL-Integration, FTS5-Volltextsuche, Personas) bei strengem Geheimnisschutz.

---

## 3. Funktionale Anforderungen (User Stories)
- **Story-1 (Sichere Server-Profile):** Als Fachanwender möchte ich lokale oder per Reverse-Proxy abgesicherte Ollama-Instanzen inklusive Bearer-API-Key / Basic-Auth (in der Hardware-geschützten iOS Keychain) und SHA-256-Zertifikats-Pinning (TOFU) anbinden, um vertraulich mit internen Modellen zu kommunizieren.
- **Story-2 (Multimodale Dokumentenanalyse):** Als Sachbearbeiter möchte ich Fotos/Kameraaufnahmen, Code-/Textdateien und PDFs (inkl. Scan-Seitenrendering) mit aktiver Kontextfenster-Prüfung (`num_ctx`) analysieren lassen, ohne dass große Anhänge die lokale SQLite-Datenbank belasten.
- **Story-3 (Datenschutz & Lebenszyklus):** Als Datenschutzverantwortlicher möchte ich deaktivierte iCloud-Backups, einen reinen RAM-Inkognito-Modus, eine Face-ID-/Touch-ID-Sperre inkl. App-Switcher-Sichtschutz, lokal begrenztes Clipboard-Kopieren mit Ablaufzeit und automatische Löschfristen (TTL) nutzen, um Art. 25 und Art. 17 DSGVO technisch durchzusetzen.
- **Story-4 (Barrierefreie Interaktion):** Als Nutzer mit motorischen oder visuellen Einschränkungen möchte ich alle Bedienelemente mit mindestens `48x48 pt` Zielgröße, VoiceOver-Zustandsansagen (inkl. gesprochener LaTeX-Formeln), Dynamic Type, Hardware-Tastaturkürzeln sowie On-Device-Sprachein- und -ausgabe bedienen können.
- **Story-5 (Plattformübergreifende Backup-Portabilität):** Als Nutzer im gemischten Gerätebestand möchte ich Chats als Markdown exportieren sowie vollständige JSON-Backups (`FullAppBackup` v1) verlustfrei zwischen Android und iOS austauschen.

---

## 4. Regulatorische Compliance-Anforderungen

### A. IT-Sicherheit & BSI IT-Grundschutz (CON.8 / APP.7 / APP.1.4)
- [x] Starke Speicherung von Zugangsdaten *at rest* in der iOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, kein iCloud-Sync) sowie `NSFileProtectionComplete` für lokale Anwendungsdateien.
- [x] Keine Speicherung von Credentials/Secrets im Repository (`gitleaks`-Gate).
- [x] Schutz vor SQL-Injection durch parametrisierte `sqlite3_bind_*`-Prepared-Statements und nicht-destruktives `INSERT ... ON CONFLICT(id) DO UPDATE`.
- [x] SSRF-Schutz gegen Zugriffe auf Loopback-, Link-Local-, CGNAT-, IPv4-mapped-IPv6- und interne RFC1918-/ULA-Netze beim URL-Textabruf (inkl. Redirect-Prüfung).
- [x] Optionaler HTTPS-/TLS-Zwang (`enforceHttpsOnly`), Modern-TLS-Konfiguration sowie Warnung/Sperre gegen Auth-Übertragung über unverschlüsseltes `http://`.
- [x] Automatisierter SAST- (`swiftlint --strict`, AST-Check), Test-/Coverage- (`>= 80 %`) und SCA-/SBOM-Lauf (`trivy`, CycloneDX) in Container & CI/CD.

### B. Datenschutz & DSGVO (Art. 25 Privacy by Design & Default)
- [x] **Datenminimierung:** Keine Telemetrie, kein Tracking (`PrivacyInfo.xcprivacy` mit `NSPrivacyTracking = false`), Ausschluss vom iCloud-/iTunes-Backup (`isExcludedFromBackup = true`).
- [x] **Pseudonymisierung:** Ausschließliche Nutzung zufälliger UUIDv4-Primärschlüssel für Chats, Nachrichten, Anhänge, Profile und eigene Personas.
- [x] **Löschkonzept:** Physisches Löschen (`DELETE` + Bereinigung von FTS5-Index und `Application Support/attachments/`), konfigurierbare Aufbewahrungsfrist (7/30/90 Tage) und automatische Bereinigung temporärer Cache-Dateien.
- [x] **Privacy by Default:** On-Device-Spracherkennung bevorzugt (`requiresOnDeviceRecognition = true`), lokal begrenztes Clipboard mit 120-Sekunden-Ablauf (`.localOnly` + `.expirationDate`), expliziter Warnhinweis bei `:cloud`-Relay-Modellen.
- [x] **Sicheres Logging:** Verbot jeglicher PII-, Prompt- oder Token-Ausgaben in `print` / `NSLog` / `Logger`.

### C. Barrierefreiheit & BITV 2.0 (EN 301 549 Kap. 11 / WCAG 2.2 AA)
- [x] Interaktive Touchflächen mindestens `48x48 pt` in allen Listen, Karten, Leisten und Sheets.
- [x] Kontrastverhältnisse mindestens `4,5:1` für Fließtext und Syntax-Highlighting (Hell-, Dunkel- und AMOLED-Schwarz-Modus).
- [x] Vollständige VoiceOver-Semantik (`.isHeader`, `.isButton`, `.isSelected`, `accessibilityValue`, `accessibilityHint`, zusammengefasste Schalter-Zeilen, gesprochene LaTeX-Formelzusammenfassung, höfliche Statusansagen).
- [x] Hardware-Tastaturbedienbarkeit (`Cmd+Return` Senden, `Esc` Generierung stoppen, klare Fokusführung) & Dynamic Type.

### D. Gebrauchstauglichkeit (ISO 9241-110)
- [x] Fehlertoleranz durch Bestätigungsdialoge (`.destructive`) vor allen endgültigen Löschaktionen (Chat, Server-Profil, Persona, Komplettlöschung).
- [x] Inline-Validierung mit konkreten Korrekturhinweisen bei der Server-URL-Konfiguration.
- [x] Allgemeinverständliche deutsche Erläuterungen für technische Modellparameter (`num_ctx`, `keep_alive`).

---

## 5. Technische Rahmenbedingungen & Architektur
- **Tech Stack:** Swift `6.0`, SwiftUI (adaptives `NavigationSplitView`), natives `SQLite3` (`libsqlite3` + FTS5), `URLSession` + `Security` (Keychain & `SecTrust` TOFU), `LocalAuthentication`, `PDFKit` + `CoreGraphics`, `Speech` + `AVFoundation`.
- **Zielplattform:** iOS / iPadOS `17.0+`.
- **Schnittstellen (APIs):** Native Ollama REST-/NDJSON-Streaming-API (`/api/tags`, `/api/show`, `/api/chat`).
- **Build & CI/CD:** Reproduzierbarer Linux-Swift-6-Container (Docker/Podman mit `swift:6.0-noble`, `libsqlite3-dev`, `swiftlint`, `llvm-cov`, `xcodegen`) sowie mehrstufige GitHub-Actions-Pipeline (`ubuntu-latest` Guardrails + `macos-15` Xcode 16 Build).
