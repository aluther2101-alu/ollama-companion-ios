import Foundation

public protocol SecretStoreProtocol: Sendable {
    func readSecret(forProfileId profileId: String) -> String
    func writeSecret(_ secret: String, forProfileId profileId: String) throws
    func deleteSecret(forProfileId profileId: String)
}

/// Thread-sicherer In-Memory-Geheimnisspeicher für isolierte Tests und flüchtige Umgebungen.
public final class InMemorySecretStore: SecretStoreProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    public init() {}

    public func readSecret(forProfileId profileId: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return storage[profileId] ?? ""
    }

    public func writeSecret(_ secret: String, forProfileId profileId: String) throws {
        lock.lock()
        defer { lock.unlock() }
        if secret.isEmpty {
            storage.removeValue(forKey: profileId)
        } else {
            storage[profileId] = secret
        }
    }

    public func deleteSecret(forProfileId profileId: String) {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: profileId)
    }
}

private struct PersistedPreferencesBundle: Codable {
    var settings: AppSettings
    var profiles: [ServerProfile]
}

/// Speichert nicht-geheime App-Einstellungen und Server-Profil-Metadaten lokal unter `appDataRootURL`
/// (vom iCloud-Backup ausgeschlossen), während API-Keys/Passwörter strikt getrennt im `SecretStoreProtocol` liegen.
public final class AppPreferencesStore: @unchecked Sendable {
    private let lock = NSLock()
    private let fileURL: URL
    private let secretStore: SecretStoreProtocol
    private var state: PersistedPreferencesBundle

    public init(storageDirectoryURL: URL, secretStore: SecretStoreProtocol) {
        try? FileManager.default.createDirectory(at: storageDirectoryURL, withIntermediateDirectories: true)
        self.fileURL = storageDirectoryURL.appendingPathComponent("preferences.json")
        self.secretStore = secretStore

        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(PersistedPreferencesBundle.self, from: data) {
            let nonEmptyProfiles = decoded.profiles.isEmpty ? [ServerProfile.defaultLocalProfile()] : decoded.profiles
            self.state = PersistedPreferencesBundle(settings: decoded.settings, profiles: nonEmptyProfiles)
        } else {
            let initialProfile = ServerProfile.defaultLocalProfile()
            self.state = PersistedPreferencesBundle(
                settings: AppSettings(activeProfileId: initialProfile.id),
                profiles: [initialProfile]
            )
            persistLocked()
        }
    }

    public var currentSettings: AppSettings {
        lock.lock()
        defer { lock.unlock() }
        return state.settings
    }

    public var currentProfiles: [ServerProfile] {
        lock.lock()
        defer { lock.unlock() }
        return state.profiles
    }

    public var currentHttpsOnlyFlag: Bool {
        currentSettings.enforceHttpsOnly
    }

    public func activeProfile() -> ServerProfile {
        lock.lock()
        defer { lock.unlock() }
        if let activeId = state.settings.activeProfileId,
           let found = state.profiles.first(where: { $0.id == activeId }) {
            return found
        }
        return state.profiles.first ?? ServerProfile.defaultLocalProfile()
    }

    public func saveProfile(_ profile: ServerProfile, plainSecretInput: String?) throws {
        lock.lock()
        defer { lock.unlock() }

        var updated = profile
        switch profile.authType {
        case .none:
            secretStore.deleteSecret(forProfileId: profile.id)
            updated.hasStoredSecret = false
        case .bearer, .basic:
            if let plainSecretInput {
                let trimmed = plainSecretInput.trimmingCharacters(in: .whitespacesAndNewlines)
                try secretStore.writeSecret(trimmed, forProfileId: profile.id)
                updated.hasStoredSecret = !trimmed.isEmpty
            } else {
                updated.hasStoredSecret = !secretStore.readSecret(forProfileId: profile.id).isEmpty
            }
        }

        if let idx = state.profiles.firstIndex(where: { $0.id == updated.id }) {
            state.profiles[idx] = updated
        } else {
            state.profiles.append(updated)
        }

        if state.settings.activeProfileId == nil || state.settings.activeProfileId?.isEmpty == true {
            state.settings.activeProfileId = updated.id
        }
        persistLocked()
    }

    public func deleteProfile(id profileId: String) {
        lock.lock()
        defer { lock.unlock() }

        secretStore.deleteSecret(forProfileId: profileId)
        var filtered = state.profiles.filter { $0.id != profileId }
        if filtered.isEmpty {
            filtered = [ServerProfile.defaultLocalProfile()]
        }
        state.profiles = filtered
        if state.settings.activeProfileId == profileId {
            state.settings.activeProfileId = filtered.first?.id
        }
        persistLocked()
    }

    public func setActiveProfile(id profileId: String) {
        updateSettings { $0.activeProfileId = profileId }
    }

    public func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        mutate(&state.settings)
        state.settings.retentionDays = max(0, state.settings.retentionDays)
        persistLocked()
    }

    public func readSecret(for profile: ServerProfile) -> String {
        secretStore.readSecret(forProfileId: profile.id)
    }

    private func persistLocked() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let encoded = try? encoder.encode(state) else { return }
        #if os(iOS)
        try? encoded.write(to: fileURL, options: [.atomic, .completeFileProtection])
        #else
        try? encoded.write(to: fileURL, options: [.atomic])
        #endif
    }
}
