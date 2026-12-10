import Foundation

public struct OllamaTagsResponse: Codable, Equatable, Sendable {
    public var models: [OllamaTagModelDto]

    public init(models: [OllamaTagModelDto] = []) {
        self.models = models
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.models = try container.decodeIfPresent([OllamaTagModelDto].self, forKey: .models) ?? []
    }
}

public struct OllamaTagModelDto: Codable, Equatable, Sendable {
    public var name: String
    public var size: Int64
    public var details: OllamaModelDetailsDto?

    public init(name: String, size: Int64 = 0, details: OllamaModelDetailsDto? = nil) {
        self.name = name
        self.size = size
        self.details = details
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try container.decode(String.self, forKey: .name)
        self.size = try container.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        self.details = try container.decodeIfPresent(OllamaModelDetailsDto.self, forKey: .details)
    }
}

public struct OllamaModelDetailsDto: Codable, Equatable, Sendable {
    public var family: String
    public var families: [String]?
    public var parameterSize: String
    public var quantizationLevel: String

    enum CodingKeys: String, CodingKey {
        case family
        case families
        case parameterSize = "parameter_size"
        case quantizationLevel = "quantization_level"
    }

    public init(
        family: String = "",
        families: [String]? = nil,
        parameterSize: String = "",
        quantizationLevel: String = ""
    ) {
        self.family = family
        self.families = families
        self.parameterSize = parameterSize
        self.quantizationLevel = quantizationLevel
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.family = try container.decodeIfPresent(String.self, forKey: .family) ?? ""
        self.families = try container.decodeIfPresent([String].self, forKey: .families)
        self.parameterSize = try container.decodeIfPresent(String.self, forKey: .parameterSize) ?? ""
        self.quantizationLevel = try container.decodeIfPresent(String.self, forKey: .quantizationLevel) ?? ""
    }
}

public struct OllamaShowRequest: Codable, Equatable, Sendable {
    public var model: String
    public init(model: String) { self.model = model }
}

public struct OllamaShowResponse: Codable, Equatable, Sendable {
    public var capabilities: [String]
    public var details: OllamaModelDetailsDto?

    public init(capabilities: [String] = [], details: OllamaModelDetailsDto? = nil) {
        self.capabilities = capabilities
        self.details = details
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.capabilities = try container.decodeIfPresent([String].self, forKey: .capabilities) ?? []
        self.details = try container.decodeIfPresent(OllamaModelDetailsDto.self, forKey: .details)
    }
}

public struct OllamaChatRequest: Codable, Equatable, Sendable {
    public var model: String
    public var messages: [OllamaChatMessageDto]
    public var stream: Bool
    public var think: Bool?
    public var keepAlive: String?
    public var options: OllamaOptionsDto?

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case stream
        case think
        case keepAlive = "keep_alive"
        case options
    }

    public init(
        model: String,
        messages: [OllamaChatMessageDto],
        stream: Bool = true,
        think: Bool? = nil,
        keepAlive: String? = nil,
        options: OllamaOptionsDto? = nil
    ) {
        self.model = model
        self.messages = messages
        self.stream = stream
        self.think = think
        self.keepAlive = keepAlive
        self.options = options
    }
}

public struct OllamaChatMessageDto: Codable, Equatable, Sendable {
    public var role: String
    public var content: String
    public var images: [String]?

    public init(role: String, content: String, images: [String]? = nil) {
        self.role = role
        self.content = content
        self.images = images
    }
}

public struct OllamaOptionsDto: Codable, Equatable, Sendable {
    public var numCtx: Int?
    public var temperature: Double?

    enum CodingKeys: String, CodingKey {
        case numCtx = "num_ctx"
        case temperature
    }

    public init(numCtx: Int? = nil, temperature: Double? = nil) {
        self.numCtx = numCtx
        self.temperature = temperature
    }
}

public struct OllamaChatChunkDto: Codable, Equatable, Sendable {
    public var model: String
    public var message: OllamaStreamMessageDto?
    public var done: Bool
    public var error: String?
    public var totalDurationNs: Int64?
    public var evalCount: Int?
    public var evalDurationNs: Int64?
    public var promptEvalCount: Int?

    enum CodingKeys: String, CodingKey {
        case model
        case message
        case done
        case error
        case totalDurationNs = "total_duration"
        case evalCount = "eval_count"
        case evalDurationNs = "eval_duration"
        case promptEvalCount = "prompt_eval_count"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.model = try container.decodeIfPresent(String.self, forKey: .model) ?? ""
        self.message = try container.decodeIfPresent(OllamaStreamMessageDto.self, forKey: .message)
        self.done = try container.decodeIfPresent(Bool.self, forKey: .done) ?? false
        self.error = try container.decodeIfPresent(String.self, forKey: .error)
        self.totalDurationNs = try container.decodeIfPresent(Int64.self, forKey: .totalDurationNs)
        self.evalCount = try container.decodeIfPresent(Int.self, forKey: .evalCount)
        self.evalDurationNs = try container.decodeIfPresent(Int64.self, forKey: .evalDurationNs)
        self.promptEvalCount = try container.decodeIfPresent(Int.self, forKey: .promptEvalCount)
    }
}

public struct OllamaStreamMessageDto: Codable, Equatable, Sendable {
    public var role: String
    public var content: String
    public var thinking: String?

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.role = try container.decodeIfPresent(String.self, forKey: .role) ?? "assistant"
        self.content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        self.thinking = try container.decodeIfPresent(String.self, forKey: .thinking)
    }
}

/// Trennt im laufenden Stream eingebettete `<think>...</think>`-Blöcke (inkl. geteilter Tag-Grenzen)
/// sauber vom sichtbaren Antworttext und führt natives `message.thinking` zusammen.
public struct ThinkingTagStreamAccumulator: Sendable {
    private var rawContentBuffer: String = ""
    private var nativeThinkingBuffer: String = ""

    public private(set) var visibleContent: String = ""
    public private(set) var extractedThinking: String = ""

    public init() {}

    public mutating func appendChunk(contentDelta: String, nativeThinkingDelta: String?) {
        if let nativeThinkingDelta, !nativeThinkingDelta.isEmpty {
            nativeThinkingBuffer.append(nativeThinkingDelta)
        }
        if !contentDelta.isEmpty {
            rawContentBuffer.append(contentDelta)
        }
        recompute()
    }

    private mutating func recompute() {
        let raw = rawContentBuffer
        var inlineThinking = ""
        var visible = ""

        var cursor = raw.startIndex
        while cursor < raw.endIndex {
            let tail = raw[cursor..<raw.endIndex]
            guard let openRange = tail.range(of: "<think>") else {
                if let partialStart = Self.findTrailingPartialTag(in: raw, from: cursor, tag: "<think>") {
                    visible.append(contentsOf: raw[cursor..<partialStart])
                } else {
                    visible.append(contentsOf: raw[cursor..<raw.endIndex])
                }
                break
            }

            visible.append(contentsOf: raw[cursor..<openRange.lowerBound])
            let contentStart = openRange.upperBound
            let afterOpen = raw[contentStart..<raw.endIndex]

            if let closeRange = afterOpen.range(of: "</think>") {
                let inside = String(raw[contentStart..<closeRange.lowerBound])
                if !inlineThinking.isEmpty && !inside.isEmpty {
                    inlineThinking.append("\n")
                }
                inlineThinking.append(inside)
                cursor = closeRange.upperBound
            } else {
                let inside: String
                if let partialClose = Self.findTrailingPartialTag(in: raw, from: contentStart, tag: "</think>") {
                    inside = String(raw[contentStart..<partialClose])
                } else {
                    inside = String(raw[contentStart..<raw.endIndex])
                }
                if !inlineThinking.isEmpty && !inside.isEmpty {
                    inlineThinking.append("\n")
                }
                inlineThinking.append(inside)
                break
            }
        }

        var combinedThinking = ""
        if !nativeThinkingBuffer.isEmpty {
            combinedThinking.append(nativeThinkingBuffer)
        }
        if !inlineThinking.isEmpty {
            if !combinedThinking.isEmpty { combinedThinking.append("\n") }
            combinedThinking.append(inlineThinking)
        }
        extractedThinking = combinedThinking.trimmingCharacters(in: .whitespacesAndNewlines)

        var trimmedVisible = visible
        while trimmedVisible.first == "\n" || trimmedVisible.first == "\r" {
            trimmedVisible.removeFirst()
        }
        visibleContent = trimmedVisible
    }

    private static func findTrailingPartialTag(in text: String, from fromIndex: String.Index, tag: String) -> String.Index? {
        let availableCount = text.distance(from: fromIndex, to: text.endIndex)
        let maxLen = min(tag.count - 1, availableCount)
        guard maxLen >= 1 else { return nil }

        for len in stride(from: maxLen, through: 1, by: -1) {
            let start = text.index(text.endIndex, offsetBy: -len)
            let suffix = text[start..<text.endIndex]
            if tag.hasPrefix(suffix) {
                return start
            }
        }
        return nil
    }
}
