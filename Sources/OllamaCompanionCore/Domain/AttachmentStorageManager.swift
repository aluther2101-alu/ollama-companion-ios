import Foundation

/// Begrenzter Stream- und Text-Leser gegen Out-Of-Memory-Angriffe (BSI IT-Grundschutz CON.8).
public enum BoundedTextReader {
    public static func readUpTo(_ source: String, maxChars: Int) -> String {
        guard maxChars > 0, !source.isEmpty else { return "" }
        if source.count <= maxChars { return source }
        let endIdx = source.index(source.startIndex, offsetBy: maxChars)
        return String(source[..<endIdx])
    }

    public static func readUpTo(_ data: Data, maxBytes: Int = 4_000_000, maxChars: Int) -> String {
        guard maxChars > 0, maxBytes > 0, !data.isEmpty else { return "" }
        var slice = data.count > maxBytes ? data.prefix(maxBytes) : data
        for _ in 0..<4 {
            if let valid = String(data: slice, encoding: .utf8) {
                return readUpTo(valid, maxChars: maxChars)
            }
            if !slice.isEmpty { slice = slice.dropLast() }
        }
        return ""
    }

    public static func readFileUpTo(url: URL, maxBytes: Int = 4_000_000, maxChars: Int) throws -> String {
        guard maxChars > 0, maxBytes > 0 else { return "" }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let raw = try handle.read(upToCount: maxBytes) ?? Data()
        return readUpTo(raw, maxBytes: maxBytes, maxChars: maxChars)
    }
}

/// Verwaltet Dateianhänge außerhalb von SQLite (`ADR-02`: Auslagerung von Bildern & Texten > 32.000 Zeichen),
/// schließt das Datenverzeichnis vom Cloud-Backup aus (`DSGVO Art. 25`) und bereinigt transiente Caches physisch.
public final class AttachmentStorageManager: @unchecked Sendable {
    public static let maxTextAttachmentChars = 250_000
    public static let maxPdfTextChars = 350_000
    public static let inlineSQLiteTextThreshold = 32_000

    public let appDataRootURL: URL
    public let cacheRootURL: URL

    public init(appDataRootURL: URL, cacheRootURL: URL) {
        self.appDataRootURL = appDataRootURL
        self.cacheRootURL = cacheRootURL
        prepareDirectoriesAndBackupExclusion()
    }

    public var persistentAttachmentsDirectory: URL {
        let dir = appDataRootURL.appendingPathComponent("attachments", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public var pendingPreviewsDirectory: URL {
        let dir = cacheRootURL.appendingPathComponent("pending_previews", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public var exportsCacheDirectory: URL {
        let dir = cacheRootURL.appendingPathComponent("exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func prepareDirectoriesAndBackupExclusion() {
        let fm = FileManager.default
        try? fm.createDirectory(at: appDataRootURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: cacheRootURL, withIntermediateDirectories: true)
        _ = persistentAttachmentsDirectory
        _ = pendingPreviewsDirectory
        _ = exportsCacheDirectory

        #if os(iOS) || os(macOS)
        var mutableRoot = appDataRootURL
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? mutableRoot.setResourceValues(resourceValues)
        #endif
    }

    public func writePendingImagePreview(jpegData: Data, prefix: String = "img") throws -> URL {
        let target = pendingPreviewsDirectory.appendingPathComponent("\(prefix)_\(UUID().uuidString.lowercased()).jpg")
        try writeProtectedData(jpegData, to: target)
        return target
    }

    /// Überführt Anhänge für persistente Chats nach `attachments/` und lagert große Texte (`> 32.000` Zeichen)
    /// auf das Dateisystem aus, damit SQLite frei von großen Blobs bleibt (`ADR-02`).
    public func promoteForPersistentChat(_ attachments: [AttachmentPayload]) -> [AttachmentPayload] {
        let fm = FileManager.default
        let targetDir = persistentAttachmentsDirectory
        let targetCanonical = targetDir.standardizedFileURL.resolvingSymlinksInPath().path

        return attachments.map { original in
            var updated = original

            if let b64 = updated.base64Image, !b64.isEmpty, updated.localPreviewPath == nil,
               let rawBytes = Data(base64Encoded: b64) {
                let dest = targetDir.appendingPathComponent("img_\(updated.id).jpg")
                if (try? writeProtectedData(rawBytes, to: dest)) != nil {
                    updated.localPreviewPath = dest.path
                }
            }
            updated.base64Image = nil

            if let srcPath = updated.localPreviewPath {
                let srcURL = URL(fileURLWithPath: srcPath)
                let srcParentCanonical = srcURL.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path
                if fm.fileExists(atPath: srcURL.path), srcParentCanonical != targetCanonical {
                    let destURL = targetDir.appendingPathComponent(srcURL.lastPathComponent)
                    if let bytes = try? Data(contentsOf: srcURL),
                       (try? writeProtectedData(bytes, to: destURL)) != nil {
                        if isManagedCacheFile(srcURL) {
                            try? fm.removeItem(at: srcURL)
                        }
                        updated.localPreviewPath = destURL.path
                    }
                }
            }

            if let inlineText = updated.extractedText, inlineText.count > Self.inlineSQLiteTextThreshold {
                let txtURL = targetDir.appendingPathComponent("txt_\(updated.id).txt")
                if let utf8 = inlineText.data(using: .utf8),
                   (try? writeProtectedData(utf8, to: txtURL)) != nil {
                    let tokens = updated.estimatedTokens > 0
                        ? updated.estimatedTokens
                        : TokenEstimator.estimateTokensForText(inlineText)
                    updated.extractedText = nil
                    updated.localTextPath = txtURL.path
                    updated.estimatedTokens = tokens
                }
            }

            return updated
        }
    }

    public func resolveText(for attachment: AttachmentPayload) -> String? {
        if let inline = attachment.extractedText, !inline.isEmpty {
            return inline
        }
        guard let path = attachment.localTextPath else { return nil }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try? BoundedTextReader.readFileUpTo(
            url: url,
            maxBytes: Self.maxPdfTextChars * 4,
            maxChars: Self.maxPdfTextChars
        )
    }

    public func resolveBase64Image(for attachment: AttachmentPayload) -> String? {
        if let inline = attachment.base64Image, !inline.isEmpty {
            return inline
        }
        guard let path = attachment.localPreviewPath else { return nil }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return data.base64EncodedString()
    }

    public func deleteAttachmentFiles(_ attachments: [AttachmentPayload]) {
        for att in attachments {
            if let preview = att.localPreviewPath {
                deleteIfManaged(URL(fileURLWithPath: preview))
            }
            if let textPath = att.localTextPath {
                deleteIfManaged(URL(fileURLWithPath: textPath))
            }
        }
    }

    public func cleanupTransientCaches(maxAgeSeconds: TimeInterval = 12 * 60 * 60) {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-maxAgeSeconds)
        for folder in ["exports", "camera", "pending_previews", "previews"] {
            let dir = cacheRootURL.appendingPathComponent(folder, isDirectory: true)
            guard let items = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in items {
                let values = try? item.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
                if values?.isRegularFile == true,
                   let modified = values?.contentModificationDate,
                   modified < cutoff {
                    try? fm.removeItem(at: item)
                }
            }
        }
    }

    public func deleteAllPersistentAttachments() {
        let fm = FileManager.default
        for dir in [persistentAttachmentsDirectory, pendingPreviewsDirectory] {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for item in items {
                try? fm.removeItem(at: item)
            }
        }
    }

    private func writeProtectedData(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
    }

    private func isManagedCacheFile(_ fileURL: URL) -> Bool {
        let canonical = fileURL.standardizedFileURL.resolvingSymlinksInPath().path
        let pendingRoot = pendingPreviewsDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        let previewsRoot = cacheRootURL.appendingPathComponent("previews").standardizedFileURL.resolvingSymlinksInPath().path
        return canonical.hasPrefix(pendingRoot + "/") || canonical.hasPrefix(previewsRoot + "/")
    }

    private func deleteIfManaged(_ fileURL: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }
        let canonical = fileURL.standardizedFileURL.resolvingSymlinksInPath().path
        let persistentRoot = persistentAttachmentsDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        if canonical.hasPrefix(persistentRoot + "/") || isManagedCacheFile(fileURL) {
            try? fm.removeItem(at: fileURL)
        }
    }
}
