import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum IPAddressBytes: Equatable, Sendable {
    case ipv4([UInt8])
    case ipv6([UInt8])
}

public enum SSRFGuardError: LocalizedError, Equatable, Sendable {
    case invalidUrl
    case unsupportedScheme
    case unresolvableHost(String)
    case blockedInternalAddress
    case redirectMissingLocation
    case tooManyRedirects
    case httpError(Int)
    case emptyReadableContent

    public var errorDescription: String? {
        switch self {
        case .invalidUrl:
            return "Ungültige Webseiten-URL."
        case .unsupportedScheme:
            return "Nur http:// oder https:// Webseiten werden unterstützt."
        case .unresolvableHost(let host):
            return "Der Hostname „\(host)“ konnte nicht aufgelöst werden."
        case .blockedInternalAddress:
            return "Zugriff auf lokale oder interne Netzwerkadressen ist aus Sicherheitsgründen blockiert (SSRF-Schutz)."
        case .redirectMissingLocation:
            return "Weiterleitung ohne gültige Zieladresse erhalten."
        case .tooManyRedirects:
            return "Zu viele Weiterleitungen beim Abruf der Webseite."
        case .httpError(let code):
            return "Webseite antwortete mit HTTP \(code)."
        case .emptyReadableContent:
            return "Auf der Webseite wurde kein lesbarer Text gefunden."
        }
    }
}

/// Prüft aufgelöste IPv4-/IPv6-Zieladressen gegen Loopback-, Link-Local-, CGNAT-, IPv4-mapped-IPv6-
/// sowie private RFC1918-/ULA-Netze (BSI IT-Grundschutz CON.8 / CON.10).
public enum SSRFGuard {
    public typealias HostResolver = @Sendable (String) throws -> [IPAddressBytes]

    public static func isBlockedInternalAddress(_ address: IPAddressBytes) -> Bool {
        switch address {
        case .ipv4(let bytes):
            guard bytes.count == 4 else { return true }
            let b0 = bytes[0]
            let b1 = bytes[1]
            if b0 == 0 || b0 == 10 || b0 == 127 { return true }
            // Carrier-Grade NAT 100.64.0.0/10
            if b0 == 100 && (64...127).contains(b1) { return true }
            // Link-Local & Cloud Metadata 169.254.0.0/16
            if b0 == 169 && b1 == 254 { return true }
            // Private RFC1918 172.16.0.0/12
            if b0 == 172 && (16...31).contains(b1) { return true }
            // Private RFC1918 192.168.0.0/16
            if b0 == 192 && b1 == 168 { return true }
            // Multicast & Reserved 224.0.0.0/3
            if b0 >= 224 { return true }
            return false

        case .ipv6(let bytes):
            guard bytes.count == 16 else { return true }
            // Unspecified ::
            if bytes.allSatisfy({ $0 == 0 }) { return true }
            // Loopback ::1
            if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true }
            // IPv4-mapped IPv6 ::ffff:a.b.c.d
            if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xff && bytes[11] == 0xff {
                return isBlockedInternalAddress(.ipv4(Array(bytes[12..<16])))
            }
            let first = bytes[0]
            let second = bytes[1]
            // Unique Local Address fc00::/7
            if (first & 0xfe) == 0xfc { return true }
            // Link-Local fe80::/10
            if first == 0xfe && (second & 0xc0) == 0x80 { return true }
            // Multicast ff00::/8
            if first == 0xff { return true }
            return false
        }
    }

    public static func resolveHostAddressesPosix(_ host: String) throws -> [IPAddressBytes] {
        let cleanHost = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = Int32(SOCK_STREAM.rawValueIfNeeded)

        var resPtr: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(cleanHost, nil, &hints, &resPtr)
        guard status == 0, let first = resPtr else {
            throw SSRFGuardError.unresolvableHost(cleanHost)
        }
        defer { freeaddrinfo(first) }

        var results: [IPAddressBytes] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let info = cursor?.pointee {
            if info.ai_family == AF_INET, let addrPtr = info.ai_addr {
                let sin = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                var rawAddr = sin.sin_addr
                let bytes = withUnsafeBytes(of: &rawAddr) { Array($0.prefix(4)) }
                let candidate = IPAddressBytes.ipv4(bytes)
                if !results.contains(candidate) { results.append(candidate) }
            } else if info.ai_family == AF_INET6, let addrPtr = info.ai_addr {
                let sin6 = addrPtr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
                var rawAddr6 = sin6.sin6_addr
                let bytes = withUnsafeBytes(of: &rawAddr6) { Array($0.prefix(16)) }
                let candidate = IPAddressBytes.ipv6(bytes)
                if !results.contains(candidate) { results.append(candidate) }
            }
            cursor = info.ai_next
        }

        if results.isEmpty {
            throw SSRFGuardError.unresolvableHost(cleanHost)
        }
        return results
    }
}

private extension BinaryInteger {
    var rawValueIfNeeded: Self { self }
}

#if canImport(Glibc)
private extension __socket_type {
    var rawValueIfNeeded: UInt32 { rawValue }
}
#endif

/// Explizit nutzergesteuerter Webseiten-Textabruf mit strengem SSRF- und Redirect-Schutz
/// sowie WebView-freier HTML-Bereinigung.
public final class WebPageTextExtractor: Sendable {
    public static let maxRedirectHops = 3
    public static let maxHtmlChars = 600_000
    public static let maxExtractedTextChars = 80_000
    private static let redirectStatusCodes: Set<Int> = [301, 302, 303, 307, 308]

    private let transport: HTTPTransport
    private let hostResolver: SSRFGuard.HostResolver

    public init(
        transport: HTTPTransport = FoundationHTTPTransport(followRedirects: false),
        hostResolver: @escaping SSRFGuard.HostResolver = SSRFGuard.resolveHostAddressesPosix
    ) {
        self.transport = transport
        self.hostResolver = hostResolver
    }

    public func detectUrlsInText(_ input: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"https?://[^\s<>"]+"#, options: [.caseInsensitive]) else {
            return []
        }
        let nsRange = NSRange(input.startIndex..<input.endIndex, in: input)
        let trimSet = CharacterSet(charactersIn: ".,;)]")
        var found: [String] = []
        for match in regex.matches(in: input, options: [], range: nsRange) {
            guard let range = Range(match.range, in: input) else { continue }
            var candidate = String(input[range])
            while let last = candidate.unicodeScalars.last, trimSet.contains(last) {
                candidate.removeLast()
            }
            if !candidate.isEmpty && !found.contains(candidate) {
                found.append(candidate)
            }
            if found.count == 3 { break }
        }
        return found
    }

    public func fetchReadableContent(targetUrl: String) async throws -> AttachmentPayload {
        var currentURL = try validateExternalUrl(targetUrl)
        var rawHtml: String?
        let anonymousProfile = ServerProfile(name: "ExternalRead", baseUrl: "https://example.invalid")

        for hop in 0...Self.maxRedirectHops {
            let request = HTTPRequestData(
                url: currentURL,
                method: "GET",
                headers: ["User-Agent": "OllamaCompanion/1.0 (iOS; Local-User-Triggered-Read)"]
            )
            let response = try await transport.send(request, profile: anonymousProfile, timeoutSeconds: 15)

            if Self.redirectStatusCodes.contains(response.statusCode) {
                guard let location = response.headerValue(for: "Location"),
                      let resolved = URL(string: location, relativeTo: currentURL)?.absoluteURL else {
                    throw SSRFGuardError.redirectMissingLocation
                }
                if hop == Self.maxRedirectHops {
                    throw SSRFGuardError.tooManyRedirects
                }
                currentURL = try validateExternalUrl(resolved.absoluteString)
                continue
            }

            guard (200..<300).contains(response.statusCode) else {
                throw SSRFGuardError.httpError(response.statusCode)
            }

            rawHtml = BoundedTextReader.readUpTo(response.body, maxBytes: 4_000_000, maxChars: Self.maxHtmlChars)
            break
        }

        guard let html = rawHtml, !html.isEmpty else {
            throw SSRFGuardError.emptyReadableContent
        }

        let (title, readableBody) = Self.extractTitleAndReadableText(fromHtml: html, fallbackTitle: currentURL.absoluteString)
        guard !readableBody.isEmpty else {
            throw SSRFGuardError.emptyReadableContent
        }

        let formatted = "Titel: \(title)\nURL: \(currentURL.absoluteString)\n\n\(readableBody)"
        return AttachmentPayload(
            name: String(title.prefix(60)),
            mimeType: "text/html",
            kind: .urlContent,
            extractedText: formatted,
            estimatedTokens: TokenEstimator.estimateTokensForText(formatted)
        )
    }

    public func validateExternalUrl(_ rawUrl: String) throws -> URL {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty,
              let url = components.url else {
            throw SSRFGuardError.invalidUrl
        }
        guard scheme == "http" || scheme == "https" else {
            throw SSRFGuardError.unsupportedScheme
        }
        let resolvedAddresses = try hostResolver(host)
        guard !resolvedAddresses.isEmpty,
              !resolvedAddresses.contains(where: SSRFGuard.isBlockedInternalAddress) else {
            throw SSRFGuardError.blockedInternalAddress
        }
        return url
    }

    public static func extractTitleAndReadableText(fromHtml html: String, fallbackTitle: String) -> (String, String) {
        let pageTitle = extractFirstTagInnerText(in: html, tagName: "title")
            .map(decodeHtmlEntities)
            .map(collapseWhitespace)
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? fallbackTitle

        var cleaned = html
        let strippedBlockTags = ["script", "style", "nav", "footer", "aside", "noscript", "svg", "iframe"]
        for tag in strippedBlockTags {
            cleaned = removeTagBlocks(in: cleaned, tagName: tag)
        }

        let preferredRegion = extractFirstTagInnerHtml(in: cleaned, tagName: "article")
            ?? extractFirstTagInnerHtml(in: cleaned, tagName: "main")
            ?? extractFirstTagInnerHtml(in: cleaned, tagName: "body")
            ?? cleaned

        let withoutTags = stripAllHtmlTags(in: preferredRegion)
        let decoded = decodeHtmlEntities(withoutTags)
        let normalized = collapseWhitespace(decoded)
        let capped = BoundedTextReader.readUpTo(normalized, maxChars: maxExtractedTextChars)
        return (pageTitle, capped)
    }

    private static func removeTagBlocks(in source: String, tagName: String) -> String {
        let pattern = "<\(tagName)\\b[^>]*>[\\s\\S]*?</\(tagName)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return source
        }
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        return regex.stringByReplacingMatches(in: source, options: [], range: range, withTemplate: " ")
    }

    private static func extractFirstTagInnerHtml(in source: String, tagName: String) -> String? {
        let pattern = "<\(tagName)\\b[^>]*>([\\s\\S]*?)</\(tagName)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        guard let match = regex.firstMatch(in: source, options: [], range: range),
              match.numberOfRanges > 1,
              let innerRange = Range(match.range(at: 1), in: source) else {
            return nil
        }
        return String(source[innerRange])
    }

    private static func extractFirstTagInnerText(in source: String, tagName: String) -> String? {
        guard let inner = extractFirstTagInnerHtml(in: source, tagName: tagName) else { return nil }
        return stripAllHtmlTags(in: inner)
    }

    private static func stripAllHtmlTags(in source: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "<[^>]+>", options: []) else {
            return source
        }
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        return regex.stringByReplacingMatches(in: source, options: [], range: range, withTemplate: " ")
    }

    private static func collapseWhitespace(_ source: String) -> String {
        source
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeHtmlEntities(_ source: String) -> String {
        let mapping: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
            ("&auml;", "ä"), ("&ouml;", "ö"), ("&uuml;", "ü"),
            ("&Auml;", "Ä"), ("&Ouml;", "Ö"), ("&Uuml;", "Ü"),
            ("&szlig;", "ß"), ("&ndash;", "–"), ("&mdash;", "—")
        ]
        var out = source
        for (entity, replacement) in mapping where out.contains(entity) {
            out = out.replacingOccurrences(of: entity, with: replacement)
        }
        return out
    }
}
