#if os(iOS)
import OllamaCompanionCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

public struct ChatWorkspaceView: View {
    @ObservedObject var viewModel: MainWorkspaceViewModel
    let biometricHardwareAvailable: Bool

    @State private var showModelAndPersonaSheet = false
    @State private var showProfilesSheet = false
    @State private var showSettingsSheet = false
    @State private var showFileImporter = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var editingMessage: MessageEntity?
    @State private var editedMessageText: String = ""
    @State private var splitVisibility: NavigationSplitViewVisibility = .automatic

    public init(viewModel: MainWorkspaceViewModel, biometricHardwareAvailable: Bool) {
        self.viewModel = viewModel
        self.biometricHardwareAvailable = biometricHardwareAvailable
    }

    private var workspaceBackgroundColor: Color {
        if viewModel.settings.themeMode == .amoled {
            return Color.black
        }
        return Color(uiColor: .systemBackground)
    }

    public var body: some View {
        NavigationSplitView(columnVisibility: $splitVisibility) {
            ChatSidebarView(
                viewModel: viewModel,
                onOpenProfiles: { showProfilesSheet = true },
                onOpenSettings: { showSettingsSheet = true }
            )
        } detail: {
            VStack(spacing: 0) {
                statusAndPrivacyBanners

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            if viewModel.activeMessages.isEmpty && viewModel.activeStream == nil {
                                emptyConversationPlaceholder
                            }

                            ForEach(viewModel.activeMessages) { message in
                                MessageCardView(
                                    message: message,
                                    isSpeaking: viewModel.speechController.speakingTargetId == message.id,
                                    onCopy: { SensitivePasteboard.copyText(message.content) },
                                    onToggleSpeak: {
                                        viewModel.speechController.toggleSpeakMarkdown(
                                            targetId: message.id,
                                            markdown: message.content
                                        )
                                    },
                                    onEdit: {
                                        editingMessage = message
                                        editedMessageText = message.content
                                    },
                                    onRegenerate: {
                                        Task { await viewModel.regenerateMessage(message) }
                                    }
                                )
                                .id(message.id)
                            }

                            if let stream = viewModel.activeStream {
                                LiveStreamingMessageCard(stream: stream)
                                    .id("live-stream-card")
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    }
                    .onChange(of: viewModel.activeMessages.count) { _, _ in
                        if let lastId = viewModel.activeMessages.last?.id {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo(lastId, anchor: .bottom)
                            }
                        }
                    }
                    .onChange(of: viewModel.activeStream?.visibleContent) { _, _ in
                        proxy.scrollTo("live-stream-card", anchor: .bottom)
                    }
                }

                Divider()

                ComposerBarView(
                    viewModel: viewModel,
                    selectedPhotoItem: $selectedPhotoItem,
                    onPickDocument: { showFileImporter = true }
                )
            }
            .background(workspaceBackgroundColor)
            .navigationTitle(viewModel.isIncognitoMode ? "Inkognito-Chat" : (viewModel.currentChatEntity?.title ?? "Ollama Companion"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showModelAndPersonaSheet = true
                    } label: {
                        Label(
                            viewModel.effectiveModelName.isEmpty ? "Modell wählen" : viewModel.effectiveModelName,
                            systemImage: "cpu"
                        )
                        .accessibleMinTouchTarget()
                    }
                    .accessibilityLabel(
                        "Modell und Persona konfigurieren, aktuell " +
                            (viewModel.effectiveModelName.isEmpty ? "kein Modell" : viewModel.effectiveModelName)
                    )

                    Button {
                        viewModel.toggleIncognitoMode()
                    } label: {
                        Image(systemName: viewModel.isIncognitoMode ? "eyeglasses.slash" : "eyeglasses")
                            .accessibleMinTouchTarget()
                    }
                    .accessibilityLabel(viewModel.isIncognitoMode ? "Inkognito-Modus deaktivieren" : "Inkognito-Modus aktivieren")
                    .accessibilityValue(viewModel.isIncognitoMode ? "Aktiv, nur im Arbeitsspeicher" : "Inaktiv")

                    Button {
                        viewModel.startNewChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .accessibleMinTouchTarget()
                    }
                    .accessibilityLabel("Neuen Chat starten")
                }
            }
        }
        .sheet(isPresented: $showModelAndPersonaSheet) {
            ModelAndPersonaSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $showProfilesSheet) {
            ServerProfilesSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $showSettingsSheet) {
            SettingsSheet(
                viewModel: viewModel,
                biometricHardwareAvailable: biometricHardwareAvailable
            )
        }
        .sheet(item: $editingMessage) { msg in
            EditUserMessageSheet(
                initialText: editedMessageText,
                onSaveAndRegenerate: { updated in
                    editingMessage = nil
                    Task { await viewModel.editMessage(msg, newText: updated) }
                },
                onCancel: { editingMessage = nil }
            )
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.pdf, .plainText, .sourceCode, .json, .image, .data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let first = urls.first {
                viewModel.importFileAttachment(from: first)
            }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    viewModel.importPhotoData(data)
                }
                selectedPhotoItem = nil
            }
        }
        .alert(
            "Gescanntes PDF erkannt",
            isPresented: Binding(
                get: { viewModel.pendingScannedPdfPrompt != nil },
                set: { if !$0 { viewModel.pendingScannedPdfPrompt = nil } }
            ),
            presenting: viewModel.pendingScannedPdfPrompt
        ) { _ in
            Button("Seiten für Vision-Modell rendern") {
                viewModel.confirmRenderScannedPdf()
            }
            Button("Abbrechen", role: .cancel) {
                viewModel.pendingScannedPdfPrompt = nil
            }
        } message: { prompt in
            Text(
                "„\(prompt.displayName)“ (\(prompt.pageCount) Seiten) enthält keinen extrahierbaren Text. " +
                    "Sollen bis zu 5 Seiten als Bild für ein Vision-Modell gerendert werden?"
            )
        }
        .alert(
            "TLS-Zertifikat prüfen (TOFU)",
            isPresented: Binding(
                get: { viewModel.pendingTofuPrompt != nil },
                set: { if !$0 { viewModel.pendingTofuPrompt = nil } }
            ),
            presenting: viewModel.pendingTofuPrompt
        ) { _ in
            Button("SHA-256-Fingerprint vertrauen & pinnen") {
                Task { await viewModel.trustPendingTofuCertificate() }
            }
            Button("Verbindung ablehnen", role: .cancel) {
                viewModel.pendingTofuPrompt = nil
            }
        } message: { tofu in
            Text(
                "Server: \(tofu.certInfo.subject)\n\nSHA-256:\n\(tofu.certInfo.sha256Fingerprint)\n\n" +
                    "Vergleiche den Fingerabdruck mit deinem Ollama-Server, bevor du ihn dauerhaft pinnst."
            )
        }
    }

    @ViewBuilder
    private var statusAndPrivacyBanners: some View {
        if viewModel.isIncognitoMode {
            BannerStripView(
                icon: "eyeglasses",
                text: "Inkognito-Modus aktiv: Nachrichten verbleiben ausschließlich im RAM und werden nicht in SQLite gespeichert.",
                tint: .purple
            )
        }

        if viewModel.isCloudRelayActive {
            BannerStripView(
                icon: "exclamationmark.shield.fill",
                text: "Datenschutz-Hinweis: Das gewählte Modell (\(viewModel.effectiveModelName)) nutzt ein externes :cloud-Relay. " +
                    "Keine sensiblen Personen- oder Dienstdaten eingeben!",
                tint: .orange
            )
        }

        let assessment = viewModel.contextAssessment
        if assessment.isWarning {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text("Kontextfenster fast voll (~\(assessment.estimatedPromptTokens) / \(assessment.configuredNumCtx) Tokens).")
                    .font(.footnote)
                Spacer()
                Button("Auf \(assessment.recommendedNumCtx) erhöhen") {
                    viewModel.applyRecommendedContextWindow()
                }
                .font(.footnote.weight(.semibold))
                .accessibleMinTouchTarget()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.14))
        }

        if let err = viewModel.bannerErrorMessage {
            HStack {
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                Text(err)
                    .font(.footnote)
                Spacer()
                Button {
                    viewModel.bannerErrorMessage = nil
                } label: {
                    Image(systemName: "xmark")
                        .accessibleMinTouchTarget()
                }
                .accessibilityLabel("Fehlermeldung schließen")
            }
            .padding(.horizontal, 14)
            .background(Color.red.opacity(0.12))
        }
    }

    private var emptyConversationPlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.laptopcomputer")
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("Souveräner lokaler KI-Arbeitsplatz")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text("Verbundenes Profil: \(viewModel.activeProfile.name)\nAlle Daten bleiben lokal auf deinem Gerät und deinem Ollama-Server.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 48)
    }
}

private struct BannerStripView: View {
    let icon: String
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(.footnote)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(tint.opacity(0.14))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Sidebar with FTS5 Search & Destructive Delete Confirmation (ISO 9241-110)

public struct ChatSidebarView: View {
    @ObservedObject var viewModel: MainWorkspaceViewModel
    let onOpenProfiles: () -> Void
    let onOpenSettings: () -> Void

    @State private var chatPendingDeletion: ChatEntity?

    public var body: some View {
        List {
            Section {
                Button {
                    viewModel.startNewChat()
                } label: {
                    Label("Neuer Chat", systemImage: "plus.bubble")
                        .frame(minHeight: 44)
                }

                Button {
                    viewModel.toggleIncognitoMode()
                } label: {
                    Label(
                        viewModel.isIncognitoMode ? "Inkognito-Sitzung beenden" : "Inkognito-Chat (nur RAM)",
                        systemImage: "eyeglasses"
                    )
                    .frame(minHeight: 44)
                }
            }

            Section("Gespeicherte Konversationen") {
                if viewModel.visibleChats.isEmpty {
                    Text(viewModel.searchQuery.isEmpty ? "Noch keine gespeicherten Chats." : "Keine Treffer in der Volltextsuche.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                ForEach(viewModel.visibleChats) { chat in
                    let isSelected = (!viewModel.isIncognitoMode && viewModel.selectedChatId == chat.id)
                    HStack {
                        Button {
                            viewModel.isIncognitoMode = false
                            viewModel.selectedChatId = chat.id
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    if chat.isPinned {
                                        Image(systemName: "pin.fill")
                                            .font(.caption)
                                            .foregroundStyle(Color.accentColor)
                                            .accessibilityLabel("Angepinnt")
                                    }
                                    Text(chat.title)
                                        .font(.body.weight(isSelected ? .semibold : .regular))
                                        .lineLimit(1)
                                }
                                Text(chat.modelName.isEmpty ? "Standardmodell" : chat.modelName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])

                        Menu {
                            Button {
                                viewModel.togglePinChat(chat)
                            } label: {
                                Label(chat.isPinned ? "Anheftung lösen" : "Anpinnen", systemImage: "pin")
                            }

                            Button {
                                viewModel.exportSingleChatMarkdown(chatId: chat.id)
                            } label: {
                                Label("Als Markdown exportieren", systemImage: "square.and.arrow.up")
                            }

                            Divider()

                            Button(role: .destructive) {
                                chatPendingDeletion = chat
                            } label: {
                                Label("Endgültig löschen", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .accessibleMinTouchTarget()
                        }
                        .accessibilityLabel("Aktionen für Chat \(chat.title)")
                    }
                }
            }
        }
        .searchable(text: $viewModel.searchQuery, prompt: "Volltextsuche (FTS5)…")
        .navigationTitle("Verlauf")
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Button(action: onOpenProfiles) {
                    Label("Server-Profile", systemImage: "server.rack")
                        .accessibleMinTouchTarget()
                }
                Spacer()
                if let shareURL = viewModel.exportedShareFileURL {
                    ShareLink(item: shareURL) {
                        Label("Markdown teilen", systemImage: "square.and.arrow.up")
                            .accessibleMinTouchTarget()
                    }
                }
                Spacer()
                Button(action: onOpenSettings) {
                    Label("Einstellungen", systemImage: "gearshape")
                        .accessibleMinTouchTarget()
                }
            }
        }
        .confirmationDialog(
            "Chat unwiderruflich löschen?",
            isPresented: Binding(
                get: { chatPendingDeletion != nil },
                set: { if !$0 { chatPendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: chatPendingDeletion
        ) { target in
            Button("Physisch löschen", role: .destructive) {
                viewModel.deleteChatConfirmed(target.id)
                chatPendingDeletion = nil
            }
            Button("Abbrechen", role: .cancel) {
                chatPendingDeletion = nil
            }
        } message: { target in
            Text("Der Chat „\(target.title)“ wird gemäß DSGVO physisch aus SQLite, dem FTS5-Suchindex und dem Dateisystem entfernt.")
        }
    }
}

// MARK: - Message Cards & Accessible Thinking Accordion

public struct MessageCardView: View {
    public let message: MessageEntity
    public let isSpeaking: Bool
    public let onCopy: () -> Void
    public let onToggleSpeak: () -> Void
    public let onEdit: () -> Void
    public let onRegenerate: () -> Void

    @State private var isThinkingExpanded = false

    public var body: some View {
        let isUser = (message.role == "user")
        let cardColor: Color = message.isError
            ? Color.red.opacity(0.14)
            : (isUser ? Color.accentColor.opacity(0.14) : Color(uiColor: .secondarySystemBackground))

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(
                    isUser ? "Du" : "Assistent",
                    systemImage: isUser ? "person.fill" : "sparkles"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(message.isError ? .red : .secondary)
                .accessibilityAddTraits(.isHeader)

                Spacer()

                if let tps = message.tokensPerSecond {
                    Text(String(format: "%.1f Tok/s", tps))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if !message.thinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ThinkingAccordionView(
                    thinkingText: message.thinking,
                    isExpanded: $isThinkingExpanded
                )
            }

            RichMarkdownView(markdown: message.content)

            HStack(spacing: 4) {
                Button(action: onCopy) {
                    Image(systemName: "doc.on.doc")
                        .accessibleMinTouchTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Nachricht kopieren")
                .accessibilityHint("Kopiert den Text lokal geschützt mit Ablaufzeit")

                Button(action: onToggleSpeak) {
                    Image(systemName: isSpeaking ? "stop.circle.fill" : "speaker.wave.2")
                        .accessibleMinTouchTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSpeaking ? "Vorlesen stoppen" : "Nachricht vorlesen")

                if isUser {
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .accessibleMinTouchTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Nachricht bearbeiten und neu generieren")
                } else {
                    Button(action: onRegenerate) {
                        Image(systemName: "arrow.clockwise")
                            .accessibleMinTouchTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Antwort neu generieren")
                }

                Spacer()
            }
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(cardColor))
    }
}

public struct ThinkingAccordionView: View {
    let thinkingText: String
    @Binding var isExpanded: Bool

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack {
                    Image(systemName: "brain")
                    Text("Gedankengang (Thinking)")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                }
                .padding(.horizontal, 10)
                .accessibleMinTouchTarget()
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(isExpanded ? "Ausgeklappt" : "Eingeklappt")
            .accessibilityHint("Doppeltippen zum Ein- oder Ausklappen des internen Modell-Gedankengangs")

            if isExpanded {
                Text(thinkingText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                    .textSelection(.enabled)
            }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }
}

private struct LiveStreamingMessageCard: View {
    let stream: ActiveStreamState
    @State private var showLiveThinking = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("\(stream.modelName) · \(stream.statusText)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Antwort wird generiert: \(stream.statusText)")

            if !stream.thinkingContent.isEmpty {
                ThinkingAccordionView(
                    thinkingText: stream.thinkingContent,
                    isExpanded: $showLiveThinking
                )
            }

            if !stream.visibleContent.isEmpty {
                RichMarkdownView(markdown: stream.visibleContent)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(uiColor: .secondarySystemBackground)))
    }
}

// MARK: - Two-Row Accessible Chat Composer (Cmd+Return & Esc Hardware Keyboard Support)

private struct ComposerBarView: View {
    @ObservedObject var viewModel: MainWorkspaceViewModel
    @Binding var selectedPhotoItem: PhotosPickerItem?
    let onPickDocument: () -> Void

    @FocusState private var isInputFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !viewModel.pendingAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(viewModel.pendingAttachments) { attachment in
                            HStack(spacing: 6) {
                                Image(systemName: iconForAttachment(attachment.kind))
                                    .font(.caption)
                                Text(attachment.name)
                                    .font(.caption)
                                    .lineLimit(1)
                                Button {
                                    viewModel.removePendingAttachment(attachment)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .accessibleMinTouchTarget()
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Anhang \(attachment.name) entfernen")
                            }
                            .padding(.leading, 10)
                            .background(Capsule().fill(Color(uiColor: .secondarySystemBackground)))
                        }
                    }
                }
            }

            let urls = viewModel.detectedUrlsInDraft
            if !urls.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(urls, id: \.self) { urlStr in
                            Button {
                                Task { await viewModel.fetchUrlAttachment(urlStr) }
                            } label: {
                                Label("Webseitentext laden: \(urlStr)", systemImage: "globe")
                                    .font(.caption)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .accessibleMinTouchTarget()
                            }
                            .buttonStyle(.bordered)
                            .accessibilityHint("Lädt den lesbaren Text der Webseite mit aktivem SSRF-Schutz")
                        }
                    }
                }
            }

            TextField("Nachricht an lokales Modell eingeben…", text: $viewModel.draftInputText, axis: .vertical)
                .lineLimit(1...6)
                .focused($isInputFocused)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .secondarySystemBackground)))
                .accessibilityLabel("Nachrichteneingabe")

            HStack(spacing: 6) {
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Image(systemName: "photo")
                        .accessibleMinTouchTarget()
                }
                .accessibilityLabel("Foto für Vision-Modell anhängen")

                Button(action: onPickDocument) {
                    Image(systemName: "paperclip")
                        .accessibleMinTouchTarget()
                }
                .accessibilityLabel("PDF-, Text- oder Codedatei anhängen")

                Button {
                    viewModel.speechController.toggleDictation(
                        preferOfflineSpeech: viewModel.settings.preferOfflineSpeech
                    ) { transcript in
                        viewModel.draftInputText = transcript
                    }
                } label: {
                    Image(systemName: viewModel.speechController.isRecordingDictation ? "waveform.circle.fill" : "mic")
                        .foregroundStyle(viewModel.speechController.isRecordingDictation ? .red : .primary)
                        .accessibleMinTouchTarget()
                }
                .accessibilityLabel(viewModel.speechController.isRecordingDictation ? "Diktat beenden" : "Spracheingabe starten")

                Spacer()

                if viewModel.activeStream != nil {
                    Button(role: .destructive) {
                        viewModel.stopGeneration()
                    } label: {
                        Label("Stopp", systemImage: "stop.fill")
                            .padding(.horizontal, 12)
                            .accessibleMinTouchTarget()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.escape, modifiers: [])
                    .accessibilityLabel("Antwort-Generierung abbrechen")
                } else {
                    let canSend = !viewModel.draftInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || !viewModel.pendingAttachments.isEmpty
                    Button {
                        Task { await viewModel.sendCurrentDraft() }
                    } label: {
                        Label("Senden", systemImage: "arrow.up.circle.fill")
                            .padding(.horizontal, 12)
                            .accessibleMinTouchTarget()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSend)
                    .keyboardShortcut(.return, modifiers: [.command])
                    .accessibilityLabel("Nachricht senden")
                    .accessibilityHint("Tastaturkürzel Befehlstaste plus Eingabetaste")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func iconForAttachment(_ kind: AttachmentKind) -> String {
        switch kind {
        case .image, .pdfScannedPage: return "photo"
        case .pdfText: return "doc.richtext"
        case .textFile: return "doc.text"
        case .urlContent: return "globe"
        }
    }
}

private struct EditUserMessageSheet: View {
    @State var text: String
    let onSaveAndRegenerate: (String) -> Void
    let onCancel: () -> Void

    init(initialText: String, onSaveAndRegenerate: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        _text = State(initialValue: initialText)
        self.onSaveAndRegenerate = onSaveAndRegenerate
        self.onCancel = onCancel
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Nachricht überarbeiten") {
                    TextEditor(text: $text)
                        .frame(minHeight: 160)
                }
                Section {
                    Text("Hinweis: Nachfolgende Antworten in diesem Verlauf werden physisch ersetzt und neu generiert.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Nachricht bearbeiten")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Neu generieren") {
                        onSaveAndRegenerate(text)
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
#endif
