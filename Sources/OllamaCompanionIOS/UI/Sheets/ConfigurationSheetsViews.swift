#if os(iOS)
import OllamaCompanionCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. Model, Persona & Parameters Sheet (ISO 9241-110 Citizen-Friendly Explanations)

public struct ModelAndPersonaSheet: View {
    @ObservedObject var viewModel: MainWorkspaceViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var params = DraftChatParameters()
    @State private var systemPromptDraft: String = ""
    @State private var showNewPersonaEditor = false
    @State private var personaPendingDeletion: PersonaEntity?

    public init(viewModel: MainWorkspaceViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    if viewModel.isLoadingModels {
                        HStack {
                            ProgressView()
                            Text("Lade verfügbare Modelle vom Server…")
                        }
                    } else if viewModel.availableModels.isEmpty {
                        Text("Keine Modelle geladen. Prüfe das aktive Server-Profil oder aktualisiere die Liste.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Sprachmodell", selection: $params.modelName) {
                            ForEach(viewModel.availableModels) { model in
                                HStack {
                                    Text(model.name)
                                    if model.supportsVision { Text("Vision") }
                                    if model.supportsThinking { Text("Thinking") }
                                }
                                .tag(model.name)
                            }
                        }
                    }

                    Button {
                        Task { await viewModel.refreshModelsFromActiveProfile() }
                    } label: {
                        Label("Modellliste neu laden", systemImage: "arrow.clockwise")
                            .frame(minHeight: 44)
                    }

                    Button(role: .destructive) {
                        Task { await viewModel.unloadCurrentModelFromVram() }
                    } label: {
                        Label("Aktives Modell sofort aus Server-VRAM entladen", systemImage: "memorychip")
                            .frame(minHeight: 44)
                    }
                    .disabled(viewModel.effectiveModelName.isEmpty)
                } header: {
                    Text("Sprachmodell").accessibilityAddTraits(.isHeader)
                }

                Section {
                    ForEach(viewModel.personas) { persona in
                        let selected = (params.personaId == persona.id)
                        HStack {
                            Button {
                                params.personaId = persona.id
                                if let defaultTemp = persona.defaultTemperature {
                                    params.temperature = defaultTemp
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(persona.name)
                                            .font(.body.weight(selected ? .semibold : .regular))
                                        if selected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    Text(persona.description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])

                            if !persona.isBuiltIn {
                                Button(role: .destructive) {
                                    personaPendingDeletion = persona
                                } label: {
                                    Image(systemName: "trash")
                                        .accessibleMinTouchTarget()
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Eigene Persona \(persona.name) löschen")
                            }
                        }
                    }

                    Button {
                        showNewPersonaEditor = true
                    } label: {
                        Label("Eigene Persona anlegen", systemImage: "plus.circle")
                            .frame(minHeight: 44)
                    }

                    TextField("Optionaler eigener System-Prompt für diesen Chat…", text: $systemPromptDraft, axis: .vertical)
                        .lineLimit(2...5)
                } header: {
                    Text("Rolle / Persona").accessibilityAddTraits(.isHeader)
                }

                Section {
                    Picker("Kontextfenster (num_ctx)", selection: $params.numCtx) {
                        ForEach(TokenEstimator.contextBuckets, id: \.self) { bucket in
                            Text("\(bucket) Tokens").tag(bucket)
                        }
                    }
                    Text(
                        "Bestimmt, wie viel Text- und Dokumentumfang das Modell gleichzeitig im Arbeitsgedächtnis behält. " +
                            "Höhere Werte benötigen mehr Server-Arbeitsspeicher (VRAM)."
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading) {
                        Text("Kreativität / Temperatur: \(String(format: "%.2f", params.temperature))")
                        Slider(value: $params.temperature, in: 0.0...1.5, step: 0.05)
                            .accessibilityLabel("Temperatur")
                            .accessibilityValue(String(format: "%.2f", params.temperature))
                    }
                    Text("Niedrige Werte (0,1–0,3) liefern präzise, sachliche Fachantworten; höhere Werte erhöhen die sprachliche Varianz.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Picker("Speicher-Vorhaltezeit (keep_alive)", selection: $params.keepAlive) {
                        Text("Sofort entladen (0s)").tag("0")
                        Text("5 Minuten (Standard)").tag("5m")
                        Text("15 Minuten").tag("15m")
                        Text("60 Minuten").tag("60m")
                    }
                    Text(
                        "Legt fest, wie lange das Sprachmodell nach einer Antwort im Server-Speicher geladen bleibt, " +
                            "um Folgefragen ohne Ladezeit zu beantworten."
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Toggle("Gedankengang (Thinking-Modus) aktivieren", isOn: $params.thinkingEnabled)
                        .frame(minHeight: 44)
                } header: {
                    Text("Modell-Parameter").accessibilityAddTraits(.isHeader)
                }
            }
            .navigationTitle("Modell & Persona")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Übernehmen") {
                        params.systemPromptOverride = systemPromptDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? nil
                            : systemPromptDraft
                        viewModel.updateActiveParameters { $0 = params }
                        dismiss()
                    }
                }
            }
            .onAppear {
                params = viewModel.currentEffectiveParameters()
                systemPromptDraft = params.systemPromptOverride ?? ""
            }
            .sheet(isPresented: $showNewPersonaEditor) {
                NewPersonaEditorSheet { created in
                    viewModel.saveCustomPersona(created)
                }
            }
            .confirmationDialog(
                "Eigene Persona löschen?",
                isPresented: Binding(
                    get: { personaPendingDeletion != nil },
                    set: { if !$0 { personaPendingDeletion = nil } }
                ),
                titleVisibility: .visible,
                presenting: personaPendingDeletion
            ) { target in
                Button("Persona physisch löschen", role: .destructive) {
                    viewModel.deleteCustomPersonaConfirmed(target.id)
                    personaPendingDeletion = nil
                }
                Button("Abbrechen", role: .cancel) {
                    personaPendingDeletion = nil
                }
            } message: { target in
                Text("Die benutzerdefinierte Persona „\(target.name)“ wird dauerhaft entfernt.")
            }
        }
    }
}

private struct NewPersonaEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var descriptionText = ""
    @State private var systemPrompt = ""

    let onSave: (PersonaEntity) -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (z. B. Bescheid-Prüfer)", text: $name)
                TextField("Kurzbeschreibung", text: $descriptionText)
                Section("System-Prompt") {
                    TextEditor(text: $systemPrompt)
                        .frame(minHeight: 140)
                }
            }
            .navigationTitle("Neue Persona")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        onSave(
                            PersonaEntity(
                                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                description: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines),
                                systemPrompt: systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
                                isBuiltIn: false
                            )
                        )
                        dismiss()
                    }
                    .disabled(
                        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                            systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
        }
    }
}

// MARK: - 2. Server Profiles Sheet (Keychain Auth, Inline URL Validation & TOFU Pinning)

public struct ServerProfilesSheet: View {
    @ObservedObject var viewModel: MainWorkspaceViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var editingProfile: ServerProfile?
    @State private var profilePendingDeletion: ServerProfile?

    public init(viewModel: MainWorkspaceViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        NavigationStack {
            List {
                if let status = viewModel.connectionStatusMessage {
                    Section {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Konfigurierte Ollama-Server") {
                    ForEach(viewModel.profiles) { profile in
                        let isActive = (viewModel.activeProfile.id == profile.id)
                        HStack {
                            Button {
                                viewModel.selectActiveProfile(profile.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(profile.name)
                                            .font(.body.weight(isActive ? .semibold : .regular))
                                        if isActive {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    Text(profile.baseUrl)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if let pin = profile.pinnedCertSha256, !pin.isEmpty {
                                        Label("TOFU SHA-256 gepinnt", systemImage: "lock.shield")
                                            .font(.caption2)
                                            .foregroundStyle(.green)
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : [.isButton])

                            Button {
                                editingProfile = profile
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .accessibleMinTouchTarget()
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Profil \(profile.name) bearbeiten")

                            Button(role: .destructive) {
                                profilePendingDeletion = profile
                            } label: {
                                Image(systemName: "trash")
                                    .accessibleMinTouchTarget()
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Profil \(profile.name) löschen")
                        }
                    }
                }

                Section {
                    Button {
                        editingProfile = ServerProfile(name: "Neuer Ollama-Server", baseUrl: "https://")
                    } label: {
                        Label("Neues Server-Profil hinzufügen", systemImage: "plus.circle")
                            .frame(minHeight: 44)
                    }
                }
            }
            .navigationTitle("Server-Profile")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .sheet(item: $editingProfile) { draft in
                ServerProfileEditorSheet(
                    initialProfile: draft,
                    httpsOnlyMode: viewModel.settings.enforceHttpsOnly,
                    onTestConnection: { candidate, secret in
                        await viewModel.testProfileConnection(candidate, plainSecret: secret)
                    },
                    onSave: { updated, secret in
                        viewModel.saveServerProfile(updated, plainSecret: secret)
                        editingProfile = nil
                    }
                )
            }
            .confirmationDialog(
                "Server-Profil löschen?",
                isPresented: Binding(
                    get: { profilePendingDeletion != nil },
                    set: { if !$0 { profilePendingDeletion = nil } }
                ),
                titleVisibility: .visible,
                presenting: profilePendingDeletion
            ) { target in
                Button("Profil & Keychain-Geheimnis löschen", role: .destructive) {
                    viewModel.deleteServerProfileConfirmed(target.id)
                    profilePendingDeletion = nil
                }
                Button("Abbrechen", role: .cancel) {
                    profilePendingDeletion = nil
                }
            } message: { target in
                Text("Das Server-Profil „\(target.name)“ sowie ein zugehöriger API-Key in der iOS Keychain werden physisch gelöscht.")
            }
        }
    }
}

private struct ServerProfileEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var profile: ServerProfile
    let httpsOnlyMode: Bool
    let onTestConnection: (ServerProfile, String?) async -> Void
    let onSave: (ServerProfile, String?) -> Void

    @State private var secretInput: String = ""
    @State private var pinnedFingerprintInput: String

    init(
        initialProfile: ServerProfile,
        httpsOnlyMode: Bool,
        onTestConnection: @escaping (ServerProfile, String?) async -> Void,
        onSave: @escaping (ServerProfile, String?) -> Void
    ) {
        _profile = State(initialValue: initialProfile)
        _pinnedFingerprintInput = State(initialValue: initialProfile.pinnedCertSha256 ?? "")
        self.httpsOnlyMode = httpsOnlyMode
        self.onTestConnection = onTestConnection
        self.onSave = onSave
    }

    private var urlValidationError: String? {
        UrlPolicyValidator.validateProfileServerUrl(profile.baseUrl, httpsOnlyMode: httpsOnlyMode)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Verbindung") {
                    TextField("Profilname", text: $profile.name)
                    TextField("Server-URL (z. B. https://ollama.intern:11434)", text: $profile.baseUrl)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    if let err = urlValidationError {
                        Label(err, systemImage: "exclamationmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section("Authentifizierung (iOS Keychain)") {
                    Picker("Methode", selection: $profile.authType) {
                        Text("Keine").tag(AuthType.none)
                        Text("Bearer API-Key").tag(AuthType.bearer)
                        Text("HTTP Basic Auth").tag(AuthType.basic)
                    }

                    if profile.authType == .basic {
                        TextField("Benutzername", text: $profile.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    if profile.authType != .none {
                        SecureField(
                            profile.hasStoredSecret
                                ? "Gespeichert in Keychain (leer lassen zum Behalten)"
                                : "API-Key oder Passwort",
                            text: $secretInput
                        )
                    }

                    if UrlPolicyValidator.shouldWarnCleartextCredentials(baseUrl: profile.baseUrl, authType: profile.authType) {
                        Label(
                            "Warnung (BSI IT-Grundschutz): Zugangsdaten über unverschlüsseltes http:// können im lokalen Netz mitgelesen werden. " +
                                "Verwende nach Möglichkeit https://.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
                }

                Section("TLS-Zertifikats-Pinning (Optional / TOFU)") {
                    TextField("SHA-256-Fingerprint (AA:BB:...)", text: $pinnedFingerprintInput)
                        .font(.caption.monospaced())
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }

                Section {
                    Button {
                        var candidate = profile
                        candidate.pinnedCertSha256 = pinnedFingerprintInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? nil
                            : pinnedFingerprintInput
                        Task {
                            await onTestConnection(candidate, secretInput.isEmpty ? nil : secretInput)
                        }
                    } label: {
                        Label("Verbindung & Modelle live testen", systemImage: "bolt.horizontal.circle")
                            .frame(minHeight: 44)
                    }
                    .disabled(urlValidationError != nil)
                }
            }
            .navigationTitle("Profil konfigurieren")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        var updated = profile
                        let pin = pinnedFingerprintInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.pinnedCertSha256 = pin.isEmpty ? nil : pin
                        onSave(updated, secretInput.isEmpty ? nil : secretInput)
                    }
                    .disabled(urlValidationError != nil || profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - 3. Settings, Privacy, Retention TTL & Portable Backup Sheet

public struct SettingsSheet: View {
    @ObservedObject var viewModel: MainWorkspaceViewModel
    let biometricHardwareAvailable: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var showBackupImporter = false
    @State private var confirmPurgeAllChats = false
    @State private var generatedBackupURL: URL?

    public init(viewModel: MainWorkspaceViewModel, biometricHardwareAvailable: Bool) {
        self.viewModel = viewModel
        self.biometricHardwareAvailable = biometricHardwareAvailable
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(
                        "Darstellung",
                        selection: Binding(
                            get: { viewModel.settings.themeMode },
                            set: { mode in viewModel.updateSettings { $0.themeMode = mode } }
                        )
                    ) {
                        Text("Systemstandard").tag(ThemeMode.system)
                        Text("Hell").tag(ThemeMode.light)
                        Text("Dunkel").tag(ThemeMode.dark)
                        Text("AMOLED-Schwarz").tag(ThemeMode.amoled)
                    }
                } header: {
                    Text("Erscheinungsbild & Kontrast").accessibilityAddTraits(.isHeader)
                }

                Section {
                    Toggle(
                        "App-Sperre (Face ID / Touch ID) & App-Umschalter-Sichtschutz",
                        isOn: Binding(
                            get: { viewModel.settings.biometricLockEnabled },
                            set: { enabled in viewModel.updateSettings { $0.biometricLockEnabled = enabled } }
                        )
                    )
                    .disabled(!biometricHardwareAvailable)
                    .frame(minHeight: 44)

                    Toggle(
                        "HTTPS-Zwang (unverschlüsseltes http:// blockieren)",
                        isOn: Binding(
                            get: { viewModel.settings.enforceHttpsOnly },
                            set: { enabled in viewModel.updateSettings { $0.enforceHttpsOnly = enabled } }
                        )
                    )
                    .frame(minHeight: 44)

                    Toggle(
                        "On-Device-Spracherkennung bevorzugen (Privacy by Default)",
                        isOn: Binding(
                            get: { viewModel.settings.preferOfflineSpeech },
                            set: { enabled in viewModel.updateSettings { $0.preferOfflineSpeech = enabled } }
                        )
                    )
                    .frame(minHeight: 44)

                    Toggle(
                        "Antworten automatisch vorlesen (TTS)",
                        isOn: Binding(
                            get: { viewModel.settings.autoReadTtsEnabled },
                            set: { enabled in viewModel.updateSettings { $0.autoReadTtsEnabled = enabled } }
                        )
                    )
                    .frame(minHeight: 44)
                } header: {
                    Text("Sicherheit, Datenschutz & Sprache").accessibilityAddTraits(.isHeader)
                }

                Section {
                    Picker(
                        "Automatische Löschfrist (nicht angepinnte Chats)",
                        selection: Binding(
                            get: { viewModel.settings.retentionDays },
                            set: { days in viewModel.updateSettings { $0.retentionDays = days } }
                        )
                    ) {
                        Text("Manuell (unbegrenzt)").tag(0)
                        Text("Nach 7 Tagen physisch löschen").tag(7)
                        Text("Nach 30 Tagen physisch löschen").tag(30)
                        Text("Nach 90 Tagen physisch löschen").tag(90)
                    }

                    Button {
                        generatedBackupURL = viewModel.exportFullBackupJson()
                    } label: {
                        Label("JSON-Vollbackup erzeugen (Android/iOS-kompatibel)", systemImage: "arrow.down.doc")
                            .frame(minHeight: 44)
                    }

                    if let backupURL = generatedBackupURL {
                        ShareLink(item: backupURL) {
                            Label("Erzeugtes JSON-Backup teilen / sichern", systemImage: "square.and.arrow.up")
                                .frame(minHeight: 44)
                        }
                    }

                    Button {
                        showBackupImporter = true
                    } label: {
                        Label("JSON-Backup importieren", systemImage: "arrow.up.doc")
                            .frame(minHeight: 44)
                    }

                    Button(role: .destructive) {
                        confirmPurgeAllChats = true
                    } label: {
                        Label("Alle lokalen Chats & Anhänge physisch löschen", systemImage: "trash.fill")
                            .frame(minHeight: 44)
                    }
                } header: {
                    Text("DSGVO-Aufbewahrung, Backup & Löschkonzept").accessibilityAddTraits(.isHeader)
                }
            }
            .navigationTitle("Einstellungen")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showBackupImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let first = urls.first {
                    viewModel.importFullBackupJson(from: first)
                }
            }
            .confirmationDialog(
                "Gesamten lokalen Verlauf unwiderruflich löschen?",
                isPresented: $confirmPurgeAllChats,
                titleVisibility: .visible
            ) {
                Button("Alles physisch löschen", role: .destructive) {
                    viewModel.purgeAllChatsConfirmed()
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Sämtliche gespeicherten Konversationen, FTS5-Suchindizes und lokalen Dateianhänge werden physisch vom Gerät entfernt.")
            }
        }
    }
}
#endif
