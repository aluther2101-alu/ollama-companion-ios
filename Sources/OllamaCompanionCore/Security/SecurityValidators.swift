import Foundation

public struct CertificateUntrustedInfo: Codable, Equatable, Sendable {
    public var subject: String
    public var issuer: String
    public var sha256Fingerprint: String
    public var validFrom: String
    public var validUntil: String

    public init(
        subject: String,
        issuer: String,
        sha256Fingerprint: String,
        validFrom: String,
        validUntil: String
    ) {
        self.subject = subject
        self.issuer = issuer
        self.sha256Fingerprint = sha256Fingerprint
        self.validFrom = validFrom
        self.validUntil = validUntil
    }
}

public struct UntrustedCertificateError: LocalizedError, Equatable, Sendable {
    public let info: CertificateUntrustedInfo

    public init(info: CertificateUntrustedInfo) {
        self.info = info
    }

    public var errorDescription: String? {
        "Nicht vertrauenswürdiges TLS-Zertifikat (\(info.sha256Fingerprint))"
    }
}

/// FIPS-180-4 SHA-256-Berechnung und zeitkonstanter Zertifikats-Fingerprint-Vergleich (TOFU / BSI IT-Grundschutz).
public enum TofuFingerprintValidator {
    private static let roundConstants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

    public static func computeSha256Fingerprint(derData: Data) -> String {
        let digest = sha256Bytes(derData)
        return digest.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    public static func normalizeFingerprint(_ raw: String) -> String {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: ":")

        if cleaned.contains(":") {
            return cleaned
        }
        var chunks: [String] = []
        var idx = cleaned.startIndex
        while idx < cleaned.endIndex {
            let next = cleaned.index(idx, offsetBy: 2, limitedBy: cleaned.endIndex) ?? cleaned.endIndex
            chunks.append(String(cleaned[idx..<next]))
            idx = next
        }
        return chunks.joined(separator: ":")
    }

    /// Zeitkonstanter Byte-Vergleich analog `MessageDigest.isEqual` zum Schutz vor Timing-Seitenkanälen.
    public static func fingerprintsMatch(_ first: String, _ second: String) -> Bool {
        let normA = Array(normalizeFingerprint(first).utf8)
        let normB = Array(normalizeFingerprint(second).utf8)
        guard !normA.isEmpty, normA.count == normB.count else {
            return false
        }
        var diff: UInt8 = 0
        for idx in 0..<normA.count {
            diff |= (normA[idx] ^ normB[idx])
        }
        return diff == 0
    }

    public static func sha256Bytes(_ data: Data) -> [UInt8] {
        var h0: UInt32 = 0x6a09e667
        var h1: UInt32 = 0xbb67ae85
        var h2: UInt32 = 0x3c6ef372
        var h3: UInt32 = 0xa54ff53a
        var h4: UInt32 = 0x510e527f
        var h5: UInt32 = 0x9b05688c
        var h6: UInt32 = 0x1f83d9ab
        var h7: UInt32 = 0x5be0cd19

        var padded = Array(data)
        let bitLen = UInt64(padded.count) * 8
        padded.append(0x80)
        while (padded.count % 64) != 56 {
            padded.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            padded.append(UInt8((bitLen >> UInt64(shift)) & 0xff))
        }

        var w = [UInt32](repeating: 0, count: 64)
        for chunkStart in stride(from: 0, to: padded.count, by: 64) {
            for idx in 0..<16 {
                let offset = chunkStart + idx * 4
                w[idx] = (UInt32(padded[offset]) << 24)
                    | (UInt32(padded[offset + 1]) << 16)
                    | (UInt32(padded[offset + 2]) << 8)
                    | UInt32(padded[offset + 3])
            }
            for idx in 16..<64 {
                let s0 = rightRotate(w[idx - 15], by: 7) ^ rightRotate(w[idx - 15], by: 18) ^ (w[idx - 15] >> 3)
                let s1 = rightRotate(w[idx - 2], by: 17) ^ rightRotate(w[idx - 2], by: 19) ^ (w[idx - 2] >> 10)
                w[idx] = w[idx - 16] &+ s0 &+ w[idx - 7] &+ s1
            }

            var a = h0, b = h1, c = h2, d = h3
            var e = h4, f = h5, g = h6, h = h7

            for idx in 0..<64 {
                let s1 = rightRotate(e, by: 6) ^ rightRotate(e, by: 11) ^ rightRotate(e, by: 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = h &+ s1 &+ ch &+ roundConstants[idx] &+ w[idx]
                let s0 = rightRotate(a, by: 2) ^ rightRotate(a, by: 13) ^ rightRotate(a, by: 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj

                h = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }

            h0 = h0 &+ a
            h1 = h1 &+ b
            h2 = h2 &+ c
            h3 = h3 &+ d
            h4 = h4 &+ e
            h5 = h5 &+ f
            h6 = h6 &+ g
            h7 = h7 &+ h
        }

        let words = [h0, h1, h2, h3, h4, h5, h6, h7]
        var out: [UInt8] = []
        out.reserveCapacity(32)
        for word in words {
            out.append(UInt8((word >> 24) & 0xff))
            out.append(UInt8((word >> 16) & 0xff))
            out.append(UInt8((word >> 8) & 0xff))
            out.append(UInt8(word & 0xff))
        }
        return out
    }

    private static func rightRotate(_ value: UInt32, by count: UInt32) -> UInt32 {
        (value >> count) | (value << (32 - count))
    }
}

/// URL-Inline-Validierung (ISO 9241-110) und HTTPS-/Klartext-Auth-Richtlinienprüfung (BSI IT-Grundschutz).
public enum UrlPolicyValidator {
    public static func validateProfileServerUrl(_ rawUrl: String, httpsOnlyMode: Bool) -> String? {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "Bitte gib eine Server-URL ein (z. B. http://192.168.178.20:11434)."
        }
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else {
            return "Die URL muss mit http:// oder https:// beginnen."
        }
        if httpsOnlyMode && !lower.hasPrefix("https://") {
            return "HTTPS-Zwang ist aktiv: Bitte verwende eine verschlüsselte https://-Adresse."
        }
        guard let components = URLComponents(string: trimmed),
              let host = components.host,
              !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Die Server-URL enthält keinen gültigen Hostnamen oder keine gültige IP-Adresse."
        }
        if let port = components.port, !(1...65535).contains(port) {
            return "Der angegebene Port muss zwischen 1 und 65535 liegen."
        }
        return nil
    }

    public static func shouldWarnCleartextCredentials(baseUrl: String, authType: AuthType) -> Bool {
        guard authType != .none else { return false }
        return baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http://")
    }
}
