#if os(iOS)
import Foundation
import LocalAuthentication
import UIKit

/// Verwaltet Face-ID-/Touch-ID-/Gerätecode-Sperre (`LocalAuthentication`) und App-Switcher-Sichtschutz
/// (iOS-Äquivalent zu Androids `FLAG_SECURE`).
@MainActor
public final class BiometricLockController: ObservableObject {
    @Published public private(set) var unlockedInSession: Bool = false
    @Published public private(set) var isHardwareAvailable: Bool = false
    @Published public private(set) var lastAuthError: String?

    public init() {
        refreshHardwareAvailability()
    }

    public func refreshHardwareAvailability() {
        let ctx = LAContext()
        var err: NSError?
        isHardwareAvailable = ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err)
    }

    public func lockSession() {
        unlockedInSession = false
    }

    public func promptUnlock() {
        let context = LAContext()
        context.localizedCancelTitle = "Abbrechen"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            lastAuthError = error?.localizedDescription ?? "Biometrie oder Gerätecode nicht eingerichtet."
            return
        }

        let reason = "Bestätige deine Identität für den Zugriff auf deine lokalen Chats."
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] success, evalError in
            let errorMessage = evalError?.localizedDescription
            Task { @MainActor in
                guard let self else { return }
                if success {
                    self.unlockedInSession = true
                    self.lastAuthError = nil
                } else {
                    self.lastAuthError = errorMessage
                }
            }
        }
    }
}

/// Hält laufende Antwort-Streams beim kurzen Wechsel in den Hintergrund aktiv (`beginBackgroundTask`).
public final class IOSBackgroundStreamGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var taskIdentifier: UIBackgroundTaskIdentifier = .invalid

    public init() {}

    public func beginIfNeeded(modelName: String) {
        Task { @MainActor in
            self.endIfNeededMain()
            let id = UIApplication.shared.beginBackgroundTask(withName: "OllamaStream-\(modelName)") { [weak self] in
                Task { @MainActor in
                    self?.endIfNeededMain()
                }
            }
            self.lock.withLock {
                self.taskIdentifier = id
            }
        }
    }

    public func endIfNeeded() {
        Task { @MainActor in
            self.endIfNeededMain()
        }
    }

    @MainActor
    private func endIfNeededMain() {
        let current = lock.withLock { () -> UIBackgroundTaskIdentifier in
            let existing = taskIdentifier
            taskIdentifier = .invalid
            return existing
        }
        if current != .invalid {
            UIApplication.shared.endBackgroundTask(current)
        }
    }
}
#endif
