import Foundation

public struct ContextWindowAssessment: Equatable, Sendable {
    public var estimatedPromptTokens: Int
    public var configuredNumCtx: Int
    public var isWarning: Bool
    public var recommendedNumCtx: Int

    public init(
        estimatedPromptTokens: Int,
        configuredNumCtx: Int,
        isWarning: Bool,
        recommendedNumCtx: Int
    ) {
        self.estimatedPromptTokens = estimatedPromptTokens
        self.configuredNumCtx = configuredNumCtx
        self.isWarning = isWarning
        self.recommendedNumCtx = recommendedNumCtx
    }
}

/// Konservative Token- & Kontextfenster-Schätzung (`num_ctx`) für deutsche Fachtexte, Code und Dateianhänge.
public enum TokenEstimator {
    public static let contextBuckets: [Int] = [4096, 8192, 16384, 32768, 65536, 131072]

    public static func estimateTokensForText(_ text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        return max(1, Int(Double(text.count) / 3.6))
    }

    public static func estimateAttachmentTokens(_ attachment: AttachmentPayload) -> Int {
        switch attachment.kind {
        case .image, .pdfScannedPage:
            return attachment.estimatedTokens > 0 ? attachment.estimatedTokens : 320
        case .textFile, .pdfText, .urlContent:
            let bodyTokens: Int
            if let extracted = attachment.extractedText {
                bodyTokens = estimateTokensForText(extracted)
            } else if attachment.estimatedTokens > 0 {
                bodyTokens = attachment.estimatedTokens
            } else {
                bodyTokens = 0
            }
            return bodyTokens + 16
        }
    }

    public static func assess(
        systemPrompt: String?,
        history: [MessageEntity],
        draftText: String,
        pendingAttachments: [AttachmentPayload],
        configuredNumCtx: Int
    ) -> ContextWindowAssessment {
        let sysTokens = systemPrompt.map(estimateTokensForText) ?? 0
        let decoder = JSONDecoder()

        let historyTokens = history
            .filter { !$0.isError }
            .reduce(0) { acc, msg in
                let attachmentTokens: Int
                if msg.attachmentsJson.isEmpty || msg.attachmentsJson == "[]" {
                    attachmentTokens = 0
                } else if let decoded = try? decoder.decode([AttachmentPayload].self, from: Data(msg.attachmentsJson.utf8)) {
                    attachmentTokens = decoded.reduce(0) { $0 + estimateAttachmentTokens($1) }
                } else {
                    attachmentTokens = 0
                }
                return acc + estimateTokensForText(msg.content) + attachmentTokens + 8
            }

        let draftTokens = estimateTokensForText(draftText)
        let pendingTokens = pendingAttachments.reduce(0) { $0 + estimateAttachmentTokens($1) }

        // +512 Tokens Reserve für die Modellantwort
        let total = sysTokens + historyTokens + draftTokens + pendingTokens + 512
        let warningThreshold = Int(Double(configuredNumCtx) * 0.88)
        let isWarning = total > warningThreshold

        let targetWithHeadroom = Int(Double(total) * 1.25)
        let bucket = contextBuckets.first(where: { $0 >= targetWithHeadroom }) ?? contextBuckets[contextBuckets.count - 1]

        return ContextWindowAssessment(
            estimatedPromptTokens: total,
            configuredNumCtx: configuredNumCtx,
            isWarning: isWarning,
            recommendedNumCtx: max(configuredNumCtx, bucket)
        )
    }
}
