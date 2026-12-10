import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct HTTPRequestData: Sendable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var body: Data?

    public init(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
    }
}

public struct HTTPResponseData: Sendable {
    public var statusCode: Int
    public var headers: [String: String]
    public var body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    public func headerValue(for name: String) -> String? {
        let lower = name.lowercased()
        return headers.first(where: { $0.key.lowercased() == lower })?.value
    }
}

public protocol HTTPTransport: Sendable {
    func send(
        _ request: HTTPRequestData,
        profile: ServerProfile,
        timeoutSeconds: TimeInterval
    ) async throws -> HTTPResponseData

    func streamLines(
        _ request: HTTPRequestData,
        profile: ServerProfile,
        timeoutSeconds: TimeInterval
    ) -> AsyncThrowingStream<String, Error>
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Plattformübergreifender Standard-HTTP-Transport (wird auf iOS durch `URLSessionTofuTransport` mit SecTrust-Pinning ergänzt).
public final class FoundationHTTPTransport: HTTPTransport, @unchecked Sendable {
    private let followRedirects: Bool

    public init(followRedirects: Bool = true) {
        self.followRedirects = followRedirects
    }

    public func send(
        _ request: HTTPRequestData,
        profile: ServerProfile,
        timeoutSeconds: TimeInterval
    ) async throws -> HTTPResponseData {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds
        let delegate: URLSessionDelegate? = followRedirects ? nil : NoRedirectDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var urlReq = URLRequest(url: request.url, timeoutInterval: timeoutSeconds)
        urlReq.httpMethod = request.method
        urlReq.httpBody = request.body
        for (key, val) in request.headers {
            urlReq.setValue(val, forHTTPHeaderField: key)
        }

        let (data, response) = try await session.data(for: urlReq)
        guard let http = response as? HTTPURLResponse else {
            throw OllamaApiError(message: "Ungültige HTTP-Antwort vom Server.")
        }
        var mappedHeaders: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            mappedHeaders[String(describing: k)] = String(describing: v)
        }
        return HTTPResponseData(statusCode: http.statusCode, headers: mappedHeaders, body: data)
    }

    public func streamLines(
        _ request: HTTPRequestData,
        profile: ServerProfile,
        timeoutSeconds: TimeInterval
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let resp = try await self.send(request, profile: profile, timeoutSeconds: timeoutSeconds)
                    guard (200..<300).contains(resp.statusCode) else {
                        let snippet = BoundedTextReader.readUpTo(resp.body, maxBytes: 4096, maxChars: 500)
                        throw OllamaApiError(
                            message: snippet.isEmpty ? "HTTP \(resp.statusCode)" : snippet,
                            httpCode: resp.statusCode
                        )
                    }
                    let fullText = String(data: resp.body, encoding: .utf8) ?? ""
                    for line in fullText.components(separatedBy: .newlines) {
                        try Task.checkCancellation()
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            continuation.yield(trimmed)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}

public enum StreamEvent: Equatable, Sendable {
    case connecting
    case delta(fullVisibleContent: String, fullThinkingContent: String)
    case completed(
        finalVisibleContent: String,
        finalThinkingContent: String,
        tokensPerSecond: Double?,
        evalCount: Int?,
        promptEvalCount: Int?,
        totalDurationMs: Int64?
    )
}

public struct OllamaApiError: LocalizedError, Equatable, Sendable {
    public let message: String
    public let httpCode: Int?

    public init(message: String, httpCode: Int? = nil) {
        self.message = message
        self.httpCode = httpCode
    }

    public var errorDescription: String? { message }
}

/// Ollama REST- & NDJSON-Streaming-Client inkl. HTTPS-Zwang, Bearer-/Basic-Auth,
/// Vision-/Thinking-Capability-Erkennung, HTTP-400-`think`-Fallback, VRAM-Unload und Auto-Titel.
public final class OllamaApiClient: @unchecked Sendable {
    private let transport: HTTPTransport
    private let secretProvider: @Sendable (ServerProfile) -> String
    private let httpsOnlyProvider: @Sendable () -> Bool
    private let cacheLock = NSLock()
    private var capabilityCache: [String: (vision: Bool, thinking: Bool)] = [:]
    private let jsonDecoder = JSONDecoder()

    public init(
        transport: HTTPTransport = FoundationHTTPTransport(),
        secretProvider: @escaping @Sendable (ServerProfile) -> String,
        httpsOnlyProvider: @escaping @Sendable () -> Bool = { false }
    ) {
        self.transport = transport
        self.secretProvider = secretProvider
        self.httpsOnlyProvider = httpsOnlyProvider
    }

    public func testConnectionAndFetchModels(
        profile: ServerProfile,
        plainSecretOverride: String? = nil
    ) async throws -> [ModelInfo] {
        let baseUrl = try validatedBaseUrl(for: profile)
        guard let tagsURL = URL(string: "\(baseUrl)/api/tags") else {
            throw OllamaApiError(message: "Ungültige Server-URL.")
        }

        let headers = buildHeaders(for: profile, plainSecretOverride: plainSecretOverride, includeJsonContentType: false)
        let req = HTTPRequestData(url: tagsURL, method: "GET", headers: headers)
        let resp = try await transport.send(req, profile: profile, timeoutSeconds: 15)

        guard (200..<300).contains(resp.statusCode) else {
            let errBody = BoundedTextReader.readUpTo(resp.body, maxBytes: 4096, maxChars: 300)
            throw OllamaApiError(
                message: "HTTP \(resp.statusCode): \(errBody.isEmpty ? "Anfrage fehlgeschlagen" : errBody)",
                httpCode: resp.statusCode
            )
        }

        let tags = try jsonDecoder.decode(OllamaTagsResponse.self, from: resp.body)
        var models: [ModelInfo] = []
        models.reserveCapacity(tags.models.count)

        for tag in tags.models {
            let caps = await fetchCapabilitiesCached(
                profile: profile,
                baseUrl: baseUrl,
                modelName: tag.name,
                plainSecretOverride: plainSecretOverride
            )
            models.append(
                ModelInfo(
                    name: tag.name,
                    sizeBytes: tag.size,
                    parameterSize: tag.details?.parameterSize ?? "",
                    quantizationLevel: tag.details?.quantizationLevel ?? "",
                    family: tag.details?.family ?? "",
                    supportsVision: caps.vision,
                    supportsThinking: caps.thinking
                )
            )
        }
        return models
    }

    public func unloadModelFromVram(profile: ServerProfile, modelName: String) async throws {
        let baseUrl = try validatedBaseUrl(for: profile)
        guard let chatURL = URL(string: "\(baseUrl)/api/chat") else {
            throw OllamaApiError(message: "Ungültige Server-URL.")
        }
        let bodyDto = OllamaChatRequest(
            model: modelName,
            messages: [],
            stream: false,
            keepAlive: "0"
        )
        let bodyData = try makeJsonEncoder().encode(bodyDto)
        let req = HTTPRequestData(
            url: chatURL,
            method: "POST",
            headers: buildHeaders(for: profile, plainSecretOverride: nil, includeJsonContentType: true),
            body: bodyData
        )
        _ = try await transport.send(req, profile: profile, timeoutSeconds: 15)
    }

    public func streamChat(
        profile: ServerProfile,
        requestPayload: OllamaChatRequest
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(.connecting)
                    let baseUrl = try self.validatedBaseUrl(for: profile)
                    do {
                        try await self.executeStreamingCall(
                            profile: profile,
                            baseUrl: baseUrl,
                            payload: requestPayload,
                            yieldEvent: { continuation.yield($0) }
                        )
                    } catch let apiError as OllamaApiError {
                        if apiError.httpCode == 400,
                           requestPayload.think != nil,
                           apiError.message.lowercased().contains("think") {
                            var fallbackPayload = requestPayload
                            fallbackPayload.think = nil
                            try await self.executeStreamingCall(
                                profile: profile,
                                baseUrl: baseUrl,
                                payload: fallbackPayload,
                                yieldEvent: { continuation.yield($0) }
                            )
                        } else {
                            throw apiError
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public func generateShortTitle(
        profile: ServerProfile,
        modelName: String,
        firstUserMessage: String
    ) async -> String? {
        guard let baseUrl = try? validatedBaseUrl(for: profile),
              let chatURL = URL(string: "\(baseUrl)/api/chat") else {
            return nil
        }

        let prompt = "Fasse folgende Anfrage in einem sehr kurzen deutschen Chat-Titel " +
            "(maximal 5 Wörter, ohne Anführungszeichen, ohne Satzzeichen am Ende) zusammen:\n\n" +
            String(firstUserMessage.prefix(400))

        let payload = OllamaChatRequest(
            model: modelName,
            messages: [OllamaChatMessageDto(role: "user", content: prompt)],
            stream: false,
            think: false,
            options: OllamaOptionsDto(numCtx: 1024, temperature: 0.2)
        )

        guard let bodyData = try? makeJsonEncoder().encode(payload) else { return nil }
        let req = HTTPRequestData(
            url: chatURL,
            method: "POST",
            headers: buildHeaders(for: profile, plainSecretOverride: nil, includeJsonContentType: true),
            body: bodyData
        )

        guard let resp = try? await transport.send(req, profile: profile, timeoutSeconds: 25),
              (200..<300).contains(resp.statusCode),
              let chunk = try? jsonDecoder.decode(OllamaChatChunkDto.self, from: resp.body) else {
            return nil
        }

        var accumulator = ThinkingTagStreamAccumulator()
        accumulator.appendChunk(
            contentDelta: chunk.message?.content ?? "",
            nativeThinkingDelta: chunk.message?.thinking
        )
        let firstLine = accumulator.visibleContent
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })

        let trimChars = CharacterSet(charactersIn: "\"„“'.: ")
        guard let cleaned = firstLine?.trimmingCharacters(in: trimChars), !cleaned.isEmpty else {
            return nil
        }
        return String(cleaned.prefix(60))
    }

    // MARK: - Private Helpers

    private func executeStreamingCall(
        profile: ServerProfile,
        baseUrl: String,
        payload: OllamaChatRequest,
        yieldEvent: (StreamEvent) -> Void
    ) async throws {
        guard let chatURL = URL(string: "\(baseUrl)/api/chat") else {
            throw OllamaApiError(message: "Ungültige Server-URL.")
        }

        let bodyData = try makeJsonEncoder().encode(payload)
        let req = HTTPRequestData(
            url: chatURL,
            method: "POST",
            headers: buildHeaders(for: profile, plainSecretOverride: nil, includeJsonContentType: true),
            body: bodyData
        )

        var accumulator = ThinkingTagStreamAccumulator()
        var finalChunk: OllamaChatChunkDto?

        for try await line in transport.streamLines(req, profile: profile, timeoutSeconds: 300) {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            let chunk = try jsonDecoder.decode(OllamaChatChunkDto.self, from: Data(trimmed.utf8))
            if let err = chunk.error, !err.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw OllamaApiError(message: err)
            }

            if let msg = chunk.message {
                accumulator.appendChunk(contentDelta: msg.content, nativeThinkingDelta: msg.thinking)
                yieldEvent(
                    .delta(
                        fullVisibleContent: accumulator.visibleContent,
                        fullThinkingContent: accumulator.extractedThinking
                    )
                )
            }

            if chunk.done {
                finalChunk = chunk
                break
            }
        }

        let evalCount = finalChunk?.evalCount
        let evalDurationNs = finalChunk?.evalDurationNs
        let tps: Double?
        if let evalCount, let evalDurationNs, evalDurationNs > 0 {
            tps = Double(evalCount) / (Double(evalDurationNs) / 1_000_000_000.0)
        } else {
            tps = nil
        }
        let durationMs = finalChunk?.totalDurationNs.map { $0 / 1_000_000 }

        yieldEvent(
            .completed(
                finalVisibleContent: accumulator.visibleContent,
                finalThinkingContent: accumulator.extractedThinking,
                tokensPerSecond: tps,
                evalCount: evalCount,
                promptEvalCount: finalChunk?.promptEvalCount,
                totalDurationMs: durationMs
            )
        )
    }

    private func fetchCapabilitiesCached(
        profile: ServerProfile,
        baseUrl: String,
        modelName: String,
        plainSecretOverride: String?
    ) async -> (vision: Bool, thinking: Bool) {
        let cacheKey = "\(baseUrl)|\(modelName)"
        let cachedHit: (vision: Bool, thinking: Bool)? = cacheLock.withLock {
            capabilityCache[cacheKey]
        }
        if let cachedHit {
            return cachedHit
        }

        let computed: (Bool, Bool)
        if let showURL = URL(string: "\(baseUrl)/api/show"),
           let reqBody = try? makeJsonEncoder().encode(OllamaShowRequest(model: modelName)),
           let resp = try? await transport.send(
               HTTPRequestData(
                   url: showURL,
                   method: "POST",
                   headers: buildHeaders(for: profile, plainSecretOverride: plainSecretOverride, includeJsonContentType: true),
                   body: reqBody
               ),
               profile: profile,
               timeoutSeconds: 12
           ),
           (200..<300).contains(resp.statusCode),
           let dto = try? jsonDecoder.decode(OllamaShowResponse.self, from: resp.body) {
            computed = Self.detectCapabilities(modelName: modelName, showResponse: dto)
        } else {
            computed = Self.detectCapabilitiesFallback(modelName: modelName)
        }

        cacheLock.withLock {
            capabilityCache[cacheKey] = computed
        }
        return computed
    }

    public static func detectCapabilities(modelName: String, showResponse: OllamaShowResponse) -> (vision: Bool, thinking: Bool) {
        let lowerCaps = showResponse.capabilities.map { $0.lowercased() }
        let families = (showResponse.details?.families ?? []).map { $0.lowercased() }
        let lowerName = modelName.lowercased()

        let vision = lowerCaps.contains("vision")
            || families.contains(where: { $0.contains("clip") || $0.contains("mllama") || $0.contains("vision") })
            || lowerName.contains("vision") || lowerName.contains("-vl") || lowerName.contains("llava")
            || lowerName.contains("pixtral") || lowerName.contains("minicpm-v") || lowerName.contains("gemma3")

        let thinking = lowerCaps.contains("thinking")
            || lowerName.contains("deepseek-r1") || lowerName.contains("qwen3")
            || lowerName.contains("qwq") || lowerName.contains("magistral")
            || lowerName.contains("gpt-oss") || lowerName.contains("think")

        return (vision, thinking)
    }

    public static func detectCapabilitiesFallback(modelName: String) -> (vision: Bool, thinking: Bool) {
        let lowerName = modelName.lowercased()
        let vision = lowerName.contains("vision") || lowerName.contains("-vl")
            || lowerName.contains("llava") || lowerName.contains("gemma3")
        let thinking = lowerName.contains("deepseek-r1") || lowerName.contains("qwen3")
            || lowerName.contains("qwq") || lowerName.contains("think")
        return (vision, thinking)
    }

    private func validatedBaseUrl(for profile: ServerProfile) throws -> String {
        let baseUrl = profile.normalizedBaseUrl
        let lower = baseUrl.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else {
            throw OllamaApiError(message: "Die Server-URL muss mit http:// oder https:// beginnen.")
        }
        if httpsOnlyProvider() && !lower.hasPrefix("https://") {
            throw OllamaApiError(
                message: "Sicherheitsrichtlinie (HTTPS-Zwang) aktiv: Unverschlüsselte Verbindung zu „\(profile.name)“ (\(baseUrl)) wurde blockiert."
            )
        }
        return baseUrl
    }

    private func buildHeaders(
        for profile: ServerProfile,
        plainSecretOverride: String?,
        includeJsonContentType: Bool
    ) -> [String: String] {
        var headers: [String: String] = ["Accept": "application/json"]
        if includeJsonContentType {
            headers["Content-Type"] = "application/json; charset=utf-8"
        }

        let secret = (plainSecretOverride ?? secretProvider(profile)).trimmingCharacters(in: .whitespacesAndNewlines)
        switch profile.authType {
        case .none:
            break
        case .bearer:
            if !secret.isEmpty {
                headers["Authorization"] = "Bearer \(secret)"
            }
        case .basic:
            let credentials = "\(profile.username.trimmingCharacters(in: .whitespacesAndNewlines)):\(secret)"
            let b64 = Data(credentials.utf8).base64EncodedString()
            headers["Authorization"] = "Basic \(b64)"
        }
        return headers
    }

    private func makeJsonEncoder() -> JSONEncoder {
        JSONEncoder()
    }
}
