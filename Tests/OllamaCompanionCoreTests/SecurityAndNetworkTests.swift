import Foundation
import OllamaCompanionCore
import XCTest

final class MockHTTPTransport: HTTPTransport, @unchecked Sendable {
    struct RecordedCall: Sendable {
        let request: HTTPRequestData
        let profile: ServerProfile
    }

    private let lock = NSLock()
    private(set) var recordedCalls: [RecordedCall] = []
    var sendHandler: (@Sendable (HTTPRequestData, ServerProfile) throws -> HTTPResponseData)?
    var streamHandler: (@Sendable (HTTPRequestData, ServerProfile) throws -> [String])?

    func send(
        _ request: HTTPRequestData,
        profile: ServerProfile,
        timeoutSeconds: TimeInterval
    ) async throws -> HTTPResponseData {
        let handler = lock.withLock {
            recordedCalls.append(RecordedCall(request: request, profile: profile))
            return sendHandler
        }
        guard let handler else {
            return HTTPResponseData(statusCode: 200, body: Data())
        }
        return try handler(request, profile)
    }

    func streamLines(
        _ request: HTTPRequestData,
        profile: ServerProfile,
        timeoutSeconds: TimeInterval
    ) -> AsyncThrowingStream<String, Error> {
        let handler = lock.withLock {
            recordedCalls.append(RecordedCall(request: request, profile: profile))
            return streamHandler
        }

        return AsyncThrowingStream { continuation in
            do {
                let lines = try handler?(request, profile) ?? []
                for line in lines {
                    continuation.yield(line)
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
    }
}

final class SecurityAndNetworkTests: XCTestCase {

    func testSha256NistVectorsAndConstantTimeTofuMatching() {
        // NIST FIPS 180-4 Testvektoren
        let emptyFp = TofuFingerprintValidator.computeSha256Fingerprint(derData: Data())
        XCTAssertEqual(
            emptyFp,
            "E3:B0:C4:42:98:FC:1C:14:9A:FB:F4:C8:99:6F:B9:24:27:AE:41:E4:64:9B:93:4C:A4:95:99:1B:78:52:B8:55"
        )

        let abcFp = TofuFingerprintValidator.computeSha256Fingerprint(derData: Data("abc".utf8))
        XCTAssertEqual(
            abcFp,
            "BA:78:16:BF:8F:01:CF:EA:41:41:40:DE:5D:AE:22:23:B0:03:61:A3:96:17:7A:9C:B4:10:FF:61:F2:00:15:AD"
        )

        let rawHex = String(repeating: "a1b2c3d4", count: 8)
        let colonUpper = Array(repeating: "A1:B2:C3:D4", count: 8).joined(separator: ":")
        let dashedLower = Array(repeating: "a1-b2-c3-d4", count: 8).joined(separator: "-")

        XCTAssertTrue(TofuFingerprintValidator.fingerprintsMatch(rawHex, colonUpper))
        XCTAssertTrue(TofuFingerprintValidator.fingerprintsMatch(rawHex, dashedLower))
        XCTAssertFalse(TofuFingerprintValidator.fingerprintsMatch(rawHex, String(colonUpper.dropLast()) + "1"))
        XCTAssertFalse(TofuFingerprintValidator.fingerprintsMatch("", ""))
    }

    func testUrlPolicyValidatorAndCleartextWarning() {
        XCTAssertNil(UrlPolicyValidator.validateProfileServerUrl("http://192.168.178.20:11434", httpsOnlyMode: false))
        XCTAssertNil(UrlPolicyValidator.validateProfileServerUrl("https://ollama.behoerde.de", httpsOnlyMode: true))

        XCTAssertNotNil(UrlPolicyValidator.validateProfileServerUrl("", httpsOnlyMode: false))
        XCTAssertNotNil(UrlPolicyValidator.validateProfileServerUrl("192.168.178.20:11434", httpsOnlyMode: false))
        XCTAssertNotNil(UrlPolicyValidator.validateProfileServerUrl("http://192.168.178.20:11434", httpsOnlyMode: true))

        XCTAssertTrue(UrlPolicyValidator.shouldWarnCleartextCredentials(baseUrl: "http://192.168.1.2:11434", authType: .bearer))
        XCTAssertFalse(UrlPolicyValidator.shouldWarnCleartextCredentials(baseUrl: "https://192.168.1.2:11434", authType: .bearer))
        XCTAssertFalse(UrlPolicyValidator.shouldWarnCleartextCredentials(baseUrl: "http://192.168.1.2:11434", authType: .none))
    }

    func testSsrfGuardBlocksInternalMetadataAndIpv4MappedIpv6Addresses() {
        let blocked: [IPAddressBytes] = [
            .ipv4([127, 0, 0, 1]),
            .ipv4([10, 0, 0, 5]),
            .ipv4([192, 168, 178, 20]),
            .ipv4([172, 16, 4, 1]),
            .ipv4([169, 254, 169, 254]),
            .ipv4([100, 64, 0, 1]),
            .ipv4([0, 0, 0, 0]),
            .ipv4([224, 0, 0, 1]),
            .ipv6([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
            .ipv6([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]),
            .ipv6([0xfd, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]),
            .ipv6([0xfe, 0x80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]),
            // IPv4-mapped IPv6 ::ffff:169.254.169.254
            .ipv6([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 169, 254, 169, 254])
        ]
        for addr in blocked {
            XCTAssertTrue(SSRFGuard.isBlockedInternalAddress(addr), "Expected blocked for \(addr)")
        }

        XCTAssertFalse(SSRFGuard.isBlockedInternalAddress(.ipv4([93, 184, 216, 34])))
        XCTAssertFalse(SSRFGuard.isBlockedInternalAddress(.ipv6([0x26, 0x06, 0x28, 0x00, 0x02, 0x20, 0x00, 0x01, 0, 0, 0, 0, 0, 0, 0, 1])))
        // IPv4-mapped public IPv6 ::ffff:93.184.216.34
        XCTAssertFalse(SSRFGuard.isBlockedInternalAddress(.ipv6([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 93, 184, 216, 34])))
    }

    func testWebPageTextExtractorReadableExtractionAndSsrfRedirectBlocking() async throws {
        let transport = MockHTTPTransport()
        transport.sendHandler = { req, _ in
            switch req.url.absoluteString {
            case "https://public.example.org/start":
                return HTTPResponseData(statusCode: 302, headers: ["Location": "https://public.example.org/artikel"])
            case "https://public.example.org/artikel":
                let html = """
                <html>
                <head><title>Beh&ouml;rden-Leitfaden KI</title><script>alert(1)</script></head>
                <body>
                    <nav>Navigation</nav>
                    <article><h1>Grunds&auml;tze</h1><p>Datenschutz und Barrierefreiheit sind Pflicht.</p></article>
                    <footer>Impressum</footer>
                </body>
                </html>
                """
                return HTTPResponseData(statusCode: 200, body: Data(html.utf8))
            case "https://evil.example.org/ssrf":
                return HTTPResponseData(statusCode: 301, headers: ["Location": "http://internal.metadata/latest"])
            default:
                return HTTPResponseData(statusCode: 404)
            }
        }

        let extractor = WebPageTextExtractor(transport: transport) { host in
            if host == "internal.metadata" {
                return [.ipv4([169, 254, 169, 254])]
            }
            return [.ipv4([93, 184, 216, 34])]
        }

        let detected = extractor.detectUrlsInText("Siehe https://public.example.org/start, und (https://a.de/x).")
        XCTAssertEqual(detected, ["https://public.example.org/start", "https://a.de/x"])

        let payload = try await extractor.fetchReadableContent(targetUrl: "https://public.example.org/start")
        XCTAssertEqual(payload.kind, .urlContent)
        XCTAssertEqual(payload.name, "Behörden-Leitfaden KI")
        XCTAssertTrue(payload.extractedText?.contains("Datenschutz und Barrierefreiheit sind Pflicht.") == true)
        XCTAssertFalse(payload.extractedText?.contains("alert(1)") == true)
        XCTAssertFalse(payload.extractedText?.contains("Navigation") == true)

        do {
            _ = try await extractor.fetchReadableContent(targetUrl: "https://evil.example.org/ssrf")
            XCTFail("Expected SSRF redirect to be blocked")
        } catch let err as SSRFGuardError {
            XCTAssertEqual(err, .blockedInternalAddress)
        }
    }

    func testThinkingTagStreamAccumulatorHandlesSplitTagsAndNativeThinking() {
        var acc = ThinkingTagStreamAccumulator()
        acc.appendChunk(contentDelta: "<thi", nativeThinkingDelta: nil)
        XCTAssertEqual(acc.visibleContent, "")

        acc.appendChunk(contentDelta: "nk>Schritt 1: Analysiere", nativeThinkingDelta: nil)
        XCTAssertEqual(acc.extractedThinking, "Schritt 1: Analysiere")
        XCTAssertEqual(acc.visibleContent, "")

        acc.appendChunk(contentDelta: " Problem</thi", nativeThinkingDelta: nil)
        acc.appendChunk(contentDelta: "nk>\nHier ist die fertige Antwort.", nativeThinkingDelta: nil)

        XCTAssertEqual(acc.extractedThinking, "Schritt 1: Analysiere Problem")
        XCTAssertEqual(acc.visibleContent, "Hier ist die fertige Antwort.")

        var nativeAcc = ThinkingTagStreamAccumulator()
        nativeAcc.appendChunk(contentDelta: "", nativeThinkingDelta: "Interner Gedanke. ")
        nativeAcc.appendChunk(contentDelta: "Sichtbare Ausgabe.", nativeThinkingDelta: "Zweiter Teil.")
        XCTAssertEqual(nativeAcc.extractedThinking, "Interner Gedanke. Zweiter Teil.")
        XCTAssertEqual(nativeAcc.visibleContent, "Sichtbare Ausgabe.")
    }

    func testOllamaApiClientAuthCapabilitiesStreamingFallbackHttpsPolicyAndTofu() async throws {
        let runtimeFixtureValue = UUID().uuidString.lowercased()
        let transport = MockHTTPTransport()
        transport.sendHandler = { req, _ in
            if req.headers["Authorization"] != "Bearer \(runtimeFixtureValue)" && req.url.host == "192.168.1.10" {
                return HTTPResponseData(statusCode: 401, body: Data("Unauthorized".utf8))
            }
            switch req.url.path {
            case "/api/tags":
                let body = """
                {"models":[{"name":"qwen3-vl:8b","size":5100000,"details":{"family":"qwen3","parameter_size":"8B","quantization_level":"Q4_K_M"}}]}
                """
                return HTTPResponseData(statusCode: 200, body: Data(body.utf8))
            case "/api/show":
                let body = """
                {"capabilities":["completion","vision","thinking"]}
                """
                return HTTPResponseData(statusCode: 200, body: Data(body.utf8))
            case "/api/chat":
                let body = """
                {"message":{"role":"assistant","content":"<think>Kurz</think>Kurzer Chat Titel"},"done":true}
                """
                return HTTPResponseData(statusCode: 200, body: Data(body.utf8))
            default:
                return HTTPResponseData(statusCode: 404)
            }
        }

        transport.streamHandler = { req, _ in
            let bodyStr = String(data: req.body ?? Data(), encoding: .utf8) ?? ""
            if bodyStr.contains("\"think\":true") {
                throw OllamaApiError(message: "model does not support think parameter", httpCode: 400)
            }
            return [
                #"{"model":"qwen3:8b","message":{"role":"assistant","content":"","thinking":"Prüfe..."},"done":false}"#,
                #"{"model":"qwen3:8b","message":{"role":"assistant","content":"Hallo "},"done":false}"#,
                #"{"model":"qwen3:8b","message":{"role":"assistant","content":"aus iOS!"},"done":false}"#,
                #"{"model":"qwen3:8b","message":{"role":"assistant","content":""},"done":true,"eval_count":25,"eval_duration":500000000,"total_duration":700000000}"#
            ]
        }

        let client = OllamaApiClient(
            transport: transport,
            secretProvider: { _ in runtimeFixtureValue },
            httpsOnlyProvider: { false }
        )
        let profile = ServerProfile(
            name: "LAN Server",
            baseUrl: "http://192.168.1.10:11434",
            authType: .bearer
        )

        let models = try await client.testConnectionAndFetchModels(profile: profile)
        XCTAssertEqual(models.count, 1)
        XCTAssertTrue(models[0].supportsVision)
        XCTAssertTrue(models[0].supportsThinking)

        // Streaming inkl. HTTP-400-Fallback ohne `think`
        let chatReq = OllamaChatRequest(
            model: "llama3.2:3b",
            messages: [OllamaChatMessageDto(role: "user", content: "Hallo")],
            think: true
        )
        var events: [StreamEvent] = []
        for try await ev in client.streamChat(profile: profile, requestPayload: chatReq) {
            events.append(ev)
        }
        let chatCalls = transport.recordedCalls.filter { $0.request.url.path == "/api/chat" }
        XCTAssertEqual(chatCalls.count, 2)
        if case .completed(let finalVisible, let finalThinking, let tps, _, _, _) = events.last {
            XCTAssertEqual(finalVisible, "Hallo aus iOS!")
            XCTAssertEqual(finalThinking, "Prüfe...")
            XCTAssertEqual(tps ?? 0, 50.0, accuracy: 0.1)
        } else {
            XCTFail("Expected completed stream event")
        }

        try await client.unloadModelFromVram(profile: profile, modelName: "qwen3-vl:8b")
        let generatedTitle = await client.generateShortTitle(
            profile: profile,
            modelName: "qwen3-vl:8b",
            firstUserMessage: "Erkläre mir ausführlich die Datenschutz-Folgenabschätzung."
        )
        XCTAssertEqual(generatedTitle, "Kurzer Chat Titel")

        // HTTPS-Zwang blockiert unverschlüsseltes http:// vor jedem Netzwerkaufruf
        let strictTransport = MockHTTPTransport()
        let strictClient = OllamaApiClient(
            transport: strictTransport,
            secretProvider: { _ in "" },
            httpsOnlyProvider: { true }
        )
        do {
            _ = try await strictClient.testConnectionAndFetchModels(profile: profile)
            XCTFail("Expected HTTPS-only policy error")
        } catch {
            XCTAssertEqual(strictTransport.recordedCalls.count, 0)
        }

        // TOFU UntrustedCertificateError wird unverändert durchgereicht
        let tofuTransport = MockHTTPTransport()
        let certInfo = CertificateUntrustedInfo(
            subject: "CN=ollama.homelab.local",
            issuer: "Self-Signed",
            sha256Fingerprint: "AA:BB:CC",
            validFrom: "2026-01-01",
            validUntil: "2028-01-01"
        )
        tofuTransport.sendHandler = { _, _ in
            throw UntrustedCertificateError(info: certInfo)
        }
        let tofuClient = OllamaApiClient(transport: tofuTransport, secretProvider: { _ in "pw" })
        let basicProfile = ServerProfile(
            name: "HTTPS Homelab",
            baseUrl: "https://ollama.homelab.local:11434",
            authType: .basic,
            username: "admin"
        )
        do {
            _ = try await tofuClient.testConnectionAndFetchModels(profile: basicProfile)
            XCTFail("Expected UntrustedCertificateError")
        } catch let untrusted as UntrustedCertificateError {
            XCTAssertEqual(untrusted.info, certInfo)
        }
    }
}
