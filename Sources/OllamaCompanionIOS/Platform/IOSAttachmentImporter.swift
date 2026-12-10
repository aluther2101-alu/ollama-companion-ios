#if os(iOS)
import CoreGraphics
import Foundation
import ImageIO
import OllamaCompanionCore
import PDFKit
import UIKit

public enum IOSPdfLoadOutcome: Sendable {
    case textReady(AttachmentPayload)
    case scannedPdfDetected(sourceURL: URL, displayName: String, pageCount: Int)
}

public enum IOSAttachmentImportError: LocalizedError {
    case unreadableFile
    case invalidImageData
    case invalidPdfDocument

    public var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return "Die ausgewählte Datei konnte nicht gelesen werden."
        case .invalidImageData:
            return "Das Bild konnte nicht dekodiert oder skaliert werden."
        case .invalidPdfDocument:
            return "Das PDF-Dokument konnte nicht geöffnet werden."
        }
    }
}

/// Speicherschonender Import von Bildern (`CGImageSource`), Text-/Codedateien (`BoundedTextReader`)
/// und PDF-Dokumenten (`PDFKit`-Textextraktion + `UIGraphicsImageRenderer`-Fallback für Scan-PDFs).
public final class IOSAttachmentImporter: @unchecked Sendable {
    private let storage: AttachmentStorageManager

    public init(storage: AttachmentStorageManager) {
        self.storage = storage
    }

    public func loadScaledImage(from fileURL: URL, maxEdgePx: Int = 1536) throws -> AttachmentPayload {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }

        let data = try Data(contentsOf: fileURL)
        let name = fileURL.lastPathComponent.isEmpty ? "bild.jpg" : fileURL.lastPathComponent
        return try loadScaledImage(from: data, fileName: name, maxEdgePx: maxEdgePx)
    }

    public func loadScaledImage(from imageData: Data, fileName: String, maxEdgePx: Int = 1536) throws -> AttachmentPayload {
        guard let imageSource = CGImageSourceCreateWithData(imageData as CFData, nil) else {
            throw IOSAttachmentImportError.invalidImageData
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdgePx
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbOptions as CFDictionary) else {
            throw IOSAttachmentImportError.invalidImageData
        }

        let uiImage = UIImage(cgImage: cgThumb)
        guard let jpegData = uiImage.jpegData(compressionQuality: 0.85) else {
            throw IOSAttachmentImportError.invalidImageData
        }

        let previewURL = try storage.writePendingImagePreview(jpegData: jpegData, prefix: "img")
        return AttachmentPayload(
            name: fileName,
            mimeType: "image/jpeg",
            kind: .image,
            localPreviewPath: previewURL.path,
            estimatedTokens: 320
        )
    }

    public func loadTextOrCodeFile(from fileURL: URL) throws -> AttachmentPayload {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }

        let content = try BoundedTextReader.readFileUpTo(
            url: fileURL,
            maxBytes: AttachmentStorageManager.maxTextAttachmentChars * 4,
            maxChars: AttachmentStorageManager.maxTextAttachmentChars
        )
        guard !content.isEmpty else {
            throw IOSAttachmentImportError.unreadableFile
        }
        let fileName = fileURL.lastPathComponent.isEmpty ? "dokument.txt" : fileURL.lastPathComponent
        return AttachmentPayload(
            name: fileName,
            mimeType: "text/plain",
            kind: .textFile,
            extractedText: content,
            estimatedTokens: TokenEstimator.estimateTokensForText(content)
        )
    }

    public func inspectAndExtractPdf(from fileURL: URL) throws -> IOSPdfLoadOutcome {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }

        guard let pdfDoc = PDFDocument(url: fileURL) else {
            throw IOSAttachmentImportError.invalidPdfDocument
        }
        let displayName = fileURL.lastPathComponent.isEmpty ? "dokument.pdf" : fileURL.lastPathComponent
        let totalPages = pdfDoc.pageCount

        var collected = ""
        for pageIdx in 0..<totalPages {
            if let pageText = pdfDoc.page(at: pageIdx)?.string {
                collected.append(pageText)
                collected.append("\n")
            }
            if collected.count >= AttachmentStorageManager.maxPdfTextChars {
                break
            }
        }

        let trimmed = BoundedTextReader.readUpTo(
            collected.trimmingCharacters(in: .whitespacesAndNewlines),
            maxChars: AttachmentStorageManager.maxPdfTextChars
        )

        if trimmed.count < 40 && totalPages > 0 {
            return .scannedPdfDetected(
                sourceURL: fileURL,
                displayName: displayName,
                pageCount: totalPages
            )
        }

        let payload = AttachmentPayload(
            name: displayName,
            mimeType: "application/pdf",
            kind: .pdfText,
            extractedText: trimmed,
            estimatedTokens: TokenEstimator.estimateTokensForText(trimmed)
        )
        return .textReady(payload)
    }

    public func renderScannedPdfPages(
        from fileURL: URL,
        displayName: String,
        maxPages: Int = 5,
        maxEdgePx: CGFloat = 1440
    ) throws -> [AttachmentPayload] {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }

        guard let pdfDoc = PDFDocument(url: fileURL) else {
            throw IOSAttachmentImportError.invalidPdfDocument
        }

        let pageLimit = min(pdfDoc.pageCount, maxPages)
        var payloads: [AttachmentPayload] = []

        for pageIdx in 0..<pageLimit {
            guard let page = pdfDoc.page(at: pageIdx) else { continue }
            let mediaBox = page.bounds(for: .mediaBox)
            let longest = max(mediaBox.width, mediaBox.height, 1.0)
            let scale = min(maxEdgePx / longest, 2.5)
            let targetSize = CGSize(
                width: max(1.0, (mediaBox.width * scale).rounded()),
                height: max(1.0, (mediaBox.height * scale).rounded())
            )

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)

            let renderedImage = renderer.image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: targetSize))
                let cgCtx = ctx.cgContext
                cgCtx.saveGState()
                cgCtx.translateBy(x: 0, y: targetSize.height)
                cgCtx.scaleBy(x: scale, y: -scale)
                page.draw(with: .mediaBox, to: cgCtx)
                cgCtx.restoreGState()
            }

            guard let jpegData = renderedImage.jpegData(compressionQuality: 0.85) else { continue }
            let previewURL = try storage.writePendingImagePreview(jpegData: jpegData, prefix: "pdf")
            payloads.append(
                AttachmentPayload(
                    name: "\(displayName) (Seite \(pageIdx + 1))",
                    mimeType: "image/jpeg",
                    kind: .pdfScannedPage,
                    localPreviewPath: previewURL.path,
                    estimatedTokens: 320
                )
            )
        }
        return payloads
    }
}
#endif
