#if os(iOS)
import OllamaCompanionCore
import SwiftUI

@main
public struct OllamaCompanionApp: App {
    @StateObject private var biometricController = BiometricLockController()
    @StateObject private var speechController: IOSSpeechController
    @StateObject private var viewModel: MainWorkspaceViewModel

    public init() {
        let appContainer = IOSAppContainer()
        let speech = IOSSpeechController()
        _speechController = StateObject(wrappedValue: speech)
        _viewModel = StateObject(wrappedValue: MainWorkspaceViewModel(container: appContainer, speechController: speech))
    }

    public var body: some Scene {
        WindowGroup {
            BiometricPrivacyRootView(
                viewModel: viewModel,
                biometricController: biometricController
            )
        }
    }
}

public struct BiometricPrivacyRootView: View {
    @ObservedObject var viewModel: MainWorkspaceViewModel
    @ObservedObject var biometricController: BiometricLockController
    @Environment(\.scenePhase) private var scenePhase

    @State private var queuedExternalURL: URL?

    public init(viewModel: MainWorkspaceViewModel, biometricController: BiometricLockController) {
        self.viewModel = viewModel
        self.biometricController = biometricController
    }

    private var requiresUnlock: Bool {
        viewModel.settings.biometricLockEnabled
            && biometricController.isHardwareAvailable
            && !biometricController.unlockedInSession
    }

    private var showAppSwitcherPrivacyShield: Bool {
        viewModel.settings.biometricLockEnabled && scenePhase != .active
    }

    private var preferredScheme: ColorScheme? {
        switch viewModel.settings.themeMode {
        case .system: return nil
        case .light: return .light
        case .dark, .amoled: return .dark
        }
    }

    public var body: some View {
        ZStack {
            if requiresUnlock {
                LockedGateView(
                    errorText: biometricController.lastAuthError,
                    onUnlockTap: { biometricController.promptUnlock() }
                )
            } else {
                ChatWorkspaceView(
                    viewModel: viewModel,
                    biometricHardwareAvailable: biometricController.isHardwareAvailable
                )
            }

            if showAppSwitcherPrivacyShield {
                AppSwitcherPrivacyShieldView()
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .preferredColorScheme(preferredScheme)
        .task {
            biometricController.refreshHardwareAvailability()
            if requiresUnlock {
                biometricController.promptUnlock()
            } else {
                await viewModel.refreshModelsFromActiveProfile()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background && viewModel.settings.biometricLockEnabled {
                biometricController.lockSession()
            } else if newPhase == .active && requiresUnlock {
                biometricController.promptUnlock()
            }
        }
        .onChange(of: requiresUnlock) { _, locked in
            if !locked, let url = queuedExternalURL {
                queuedExternalURL = nil
                viewModel.handleIncomingExternalURL(url)
            }
        }
        .onOpenURL { incomingURL in
            if requiresUnlock {
                queuedExternalURL = incomingURL
            } else {
                viewModel.handleIncomingExternalURL(incomingURL)
            }
        }
    }
}

private struct LockedGateView: View {
    let errorText: String?
    let onUnlockTap: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 52))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            Text("App ist gesperrt")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            Text("Bestätige deine Identität per Face ID, Touch ID oder Gerätecode.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            if let errorText, !errorText.isEmpty {
                Text(errorText)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Button(action: onUnlockTap) {
                Label("Entsperren", systemImage: "faceid")
                    .font(.headline)
                    .padding(.horizontal, 24)
                    .frame(minWidth: 48, minHeight: 48)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityHint("Startet die biometrische Authentifizierung")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }
}

private struct AppSwitcherPrivacyShieldView: View {
    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThickMaterial)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "eye.slash.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.primary)
                Text("Ollama Companion – Sichtschutz aktiv")
                    .font(.headline)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Sichtschutz im App-Umschalter aktiv")
    }
}
#endif
