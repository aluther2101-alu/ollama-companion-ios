#if canImport(Security) && os(iOS)
import Foundation
import OllamaCompanionCore
import Security

private final class TofuChallengeDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let pinnedFingerprint: String?
    private let lock = NSLock()
    private var capturedUntrustedError: UntrustedCertificateError?

    init(pinnedFingerprint: String?) {
        let trimmed = pinnedFingerprint?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.pinnedFingerprint = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    var untrustedError: UntrustedCertificateError? {
        lock.lock()
        defer { lock.unlock() }
        return capturedUntrustedError
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        evaluate(challenge: challenge, completionHandler: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        evaluate(challenge: challenge, completionHandler: completionHandler)
    }

    private func evaluate(
        challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let serverTrust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        var trustError: CFError?
        let systemTrusted = SecTrustEvaluateWithError(serverTrust, &trustError)

        guard let certChain = SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate],
              let leafCert = certChain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        let derData = SecCertificateCopyData(leafCert) as Data
        let actualFingerprint = TofuFingerprintValidator.computeSha256Fingerprint(derData: derData)
        let subjectSummary = (SecCertificateCopySubjectSummary(leafCert) as String?) ?? challenge.protectionSpace.host

        if let pinned = pinnedFingerprint {
            if TofuFingerprintValidator.fingerprintsMatch(actualFingerprint, pinned) {
                completionHandler(.useCredential, URLCredential(trust: serverTrust))
                return
            } else {
                recordUntrusted(subject: subjectSummary, fingerprint: actualFingerprint)
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
        }

        if systemTrusted {
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
            return
        }

        recordUntrusted(subject: subjectSummary, fingerprint: actualFingerprint)
        completionHandler(.cancelAuthenticationChallenge, nil)
    }

    private func recordUntrusted(subject: String, fingerprint: String) {
        let info = CertificateUntrustedInfo(
            subject: subject,
            issuer: "Nicht im iOS-System-Truststore verankert (Selbstsigniert / Private CA)",
            sha256Fingerprint: fingerprint,
            validFrom: "Prüfung über SHA-256-Fingerprint (TOFU)",
            validUntil: "Bis Zertifikatswechsel"
        )
        lock.lock()
        capturedUntrustedError = UntrustedCertificateError(info: info)
        lock.unlock()
    }
}

/// Nativer iOS-HTTP/NDJSON-Transport auf Basis von `URLSession` mit Modern-TLS (TLS 1.2/1.3)
/// und zeitkonstantem SHA-256-Blattzertifikats-Pinning (TOFU).
public final class URLSessionTofuTransport: HTTPTransport, @unchecked Sendable {
    public init() {}

    public func send(
        _ request: HTTPRequestData,
        profile: ServerProfile,
        timeoutSeconds: TimeInterval
    ) async throws -> HTTPResponseData {
        let delegate = TofuChallengeDelegate(pinnedFingerprint: profile.pinnedCertSha256)
        let session = makeSession(timeoutSeconds: timeoutSeconds, delegate: delegate)
        defer { session.finishTasksAndInvalidate() }

        let urlReq = buildURLRequest(from: request, timeoutSeconds: timeoutSeconds)
        do {
            let (data, response) = try await session.data(for: urlReq)
            guard let http = response as? HTTPURLResponse else {
                throw OllamaApiError(message: "Ungültige Serverantwort erhalten.")
            }
            return HTTPResponseData(
                statusCode: http.statusCode,
                headers: mapHeaders(http.allHeaderFields),
                body: data
            )
        } catch {
            if let untrusted = delegate.untrustedError {
                throw untrusted
            }
            throw error
        }
    }

    public func streamLines(
        _ request: HTTPRequestData,
        profile: ServerProfile,
        timeoutSeconds: TimeInterval
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let delegate = TofuChallengeDelegate(pinnedFingerprint: profile.pinnedCertSha256)
                let session = self.makeSession(timeoutSeconds: timeoutSeconds, delegate: delegate)
                defer { session.finishTasksAndInvalidate() }

                let urlReq = self.buildURLRequest(from: request, timeoutSeconds: timeoutSeconds)
                do {
                    let (byteStream, response) = try await session.bytes(for: urlReq)
                    guard let http = response as? HTTPURLResponse else {
                        throw OllamaApiError(message: "Kein gültiger HTTP-Stream vom Server.")
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        var errBytes: [UInt8] = []
                        for try await byte in byteStream {
                            errBytes.append(byte)
                            if errBytes.count >= 2048 { break }
                        }
                        let errText = BoundedTextReader.readUpTo(Data(errBytes), maxBytes: 2048, maxChars: 500)
                        throw OllamaApiError(
                            message: errText.isEmpty ? "HTTP \(http.statusCode)" : errText,
                            httpCode: http.statusCode
                        )
                    }

                    for try await line in byteStream.lines {
                        try Task.checkCancellation()
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            continuation.yield(trimmed)
                        }
                    }
                    continuation.finish()
                } catch {
                    if let untrusted = delegate.untrustedError {
                        continuation.finish(throwing: untrusted)
                    } else {
                        continuation.finish(throwing: error)
                    }
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func makeSession(timeoutSeconds: TimeInterval, delegate: URLSessionDelegate) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        config.urlCache = nil
        config.httpCookieStorage = nil
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    private func buildURLRequest(from request: HTTPRequestData, timeoutSeconds: TimeInterval) -> URLRequest {
        var urlReq = URLRequest(url: request.url, timeoutInterval: timeoutSeconds)
        urlReq.httpMethod = request.method
        urlReq.httpBody = request.body
        for (key, value) in request.headers {
            urlReq.setValue(value, forHTTPHeaderField: key)
        }
        return urlReq
    }

    private func mapHeaders(_ raw: [AnyHashable: Any]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in raw {
            result[String(describing: key)] = String(describing: value)
        }
        return result
    }
}
#endif
