# Projekt-Regeln für KI-Assistenten (Behördliches Vibe-Coding SOP – iOS)

Du arbeitest an **Ollama Companion (iOS)** (`de.localai.ollamacompanion.ios`), einer nativen iOS-/iPadOS-App (Swift 6, SwiftUI, SQLite3/FTS5, URLSession, Keychain) nach behördlichem Qualitäts- und Sicherheitsstandard (**BSI IT-Grundschutz**, **DSGVO Art. 25**, **BITV 2.0 / EN 301 549**, **ISO 9241-110**).

## 1. Zwingende Sicherheits- & Datenbank-Leitplanken
- **Kein `INSERT OR REPLACE` bei Foreign Keys:** Verwende in SQLite für `chats`, `messages` und `personas` ausschließlich `INSERT INTO ... ON CONFLICT(id) DO UPDATE SET ...` oder explizite `UPDATE`-Statements – niemals `INSERT OR REPLACE`, da SQLite sonst per `DELETE` + `ON DELETE CASCADE` verknüpfte Nachrichten löscht. Nutze ausschließlich parametrisierte `sqlite3_bind_*`-Aufrufe (keine String-Interpolation in SQL).
- **Keine großen Blobs in SQLite:** Speichere niemals Base64-kodierte Bilder oder große Dokumenttexte (`> 32.000` Zeichen) direkt in SQLite-Spalten. Nutze `AttachmentStorageManager.promoteForPersistentChat()` (`Application Support/OllamaCompanion/attachments/`).
- **Stream-Begrenzung gegen OOM:** Lies externe Dateien oder HTTP-Antworten niemals unbegrenzt in den Speicher; verwende stets `BoundedTextReader.readUpTo(data:maxChars:)` bzw. Byte-Limits.
- **Geheimnisschutz & TLS:** Keine hartcodierten Secrets, kein PII-/Token-Logging (`print` / `NSLog`), Speicherung von API-Keys ausschließlich in der iOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), zeitkonstanter Fingerprint-Vergleich (`TofuFingerprintValidator.fingerprintsMatch`) und Modern-TLS für HTTPS.
- **SSRF-Schutz:** Externe URL-Abrufe (`WebPageTextExtractor`) müssen Ziel-IPs vor jedem Request und nach jedem Redirect gegen Loopback-, Link-Local-, CGNAT-, IPv4-mapped-IPv6- und private RFC1918-/ULA-Netze prüfen.

## 2. Datenschutz (DSGVO Art. 25 Privacy by Design & Default)
- Verwende ausschließlich **UUIDv4** als Primärschlüssel (Ausnahme: feste `builtin_*`-Kennungen für mitgelieferte Standard-Personas).
- Setze `isExcludedFromBackup = true` auf dem lokalen Anwendungsdatenverzeichnis, um iCloud-/iTunes-Datenabfluss zu verhindern.
- Löschoperationen müssen Daten **physisch** entfernen (`DELETE` in SQLite + FTS5-Bereinigung + Löschen zugehöriger Dateien im Dateisystem).
- Kopieraktionen in die Zwischenablage müssen über `SensitivePasteboard` mit `.localOnly: true` und Ablaufzeit (`120 s`) erfolgen.
- Im Inkognito-Modus dürfen keinerlei Daten in SQLite oder persistente Verzeichnisse geschrieben werden.

## 3. Barrierefreiheit (BITV 2.0 / WCAG 2.2 AA) & Usability (ISO 9241-110)
- **Touch-Targets:** Interaktive SwiftUI-Elemente müssen mindestens `48x48 pt` (`minWidth: 48, minHeight: 48` + `.contentShape(Rectangle())`) aufweisen.
- **VoiceOver-Semantik:**
  - Einklappbare Bereiche benötigen `.accessibilityAddTraits(.isButton)`, `accessibilityValue` ("Ausgeklappt"/"Eingeklappt") und `accessibilityHint`.
  - Überschriften erhalten `.accessibilityAddTraits(.isHeader)`, LaTeX-Formeln `.accessibilityElement(children: .ignore)` mit sprechendem deutschem `accessibilityLabel`.
- **Kontraste:** Alle Text- und Syntax-Highlighting-Farben müssen mindestens `4,5:1` Kontrast zum Hintergrund einhalten.
- **Fehlertoleranz:** Jede destruktive Löschaktion im UI erfordert einen expliziten Bestätigungsdialog (`.destructive`).

## 4. Verifikation & Definition of Done (DoD)
- Jede Änderung muss `./scripts/build-in-container.sh` (Swift-6-Build, Unit-Tests, Coverage `>= 80 %`, SwiftLint Strict, iOS-AST-Syntaxcheck, PII-/SQL-Guardrails & XcodeGen) fehlerfrei bestehen.
- Halte `Context.md` und `BACKLOG.md` nach jedem abgeschlossenen Micro-Sprint aktuell.
