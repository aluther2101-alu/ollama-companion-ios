import Foundation

// MARK: - 1. Speech Markdown Sanitizer (TTS / Barrierefreiheit)

public enum SpeechMarkdownSanitizer {
    public static func sanitizeForSpeech(_ markdown: String) -> String {
        var text = markdown
        text = replaceRegex(in: text, pattern: #"```[\s\S]*?```"#, template: " Codeabschnitt. ")
        text = replaceRegex(in: text, pattern: #"`([^`]+)`"#, template: "$1")
        text = replaceRegex(in: text, pattern: #"!\[([^\]]*)\]\([^)]+\)"#, template: "Bild $1")
        text = replaceRegex(in: text, pattern: #"\[([^\]]+)\]\([^)]+\)"#, template: "$1")
        text = replaceRegex(in: text, pattern: #"(?m)^#{1,6}\s*"#, template: "")
        text = replaceRegex(in: text, pattern: #"(\*\*|__)(.*?)\1"#, template: "$2")
        text = replaceRegex(in: text, pattern: #"(\*|_)(.*?)\1"#, template: "$2")
        text = replaceRegex(in: text, pattern: #"<[^>]+>"#, template: " ")
        text = replaceRegex(in: text, pattern: #"\s+"#, template: " ")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replaceRegex(in source: String, pattern: String, template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return source
        }
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        return regex.stringByReplacingMatches(in: source, options: [], range: range, withTemplate: template)
    }
}

// MARK: - 2. WCAG 2.2 AA / BITV 2.0 Code Syntax Highlighter (>= 4.5:1 Contrast)

public struct RGBAColor: Equatable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(hex: UInt32) {
        self.red = UInt8((hex >> 16) & 0xff)
        self.green = UInt8((hex >> 8) & 0xff)
        self.blue = UInt8(hex & 0xff)
    }

    public var relativeLuminance: Double {
        func linearize(_ channel: UInt8) -> Double {
            let srgb = Double(channel) / 255.0
            return srgb <= 0.03928 ? (srgb / 12.92) : pow((srgb + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
    }

    public func contrastRatio(against other: RGBAColor) -> Double {
        let l1 = max(relativeLuminance, other.relativeLuminance)
        let l2 = min(relativeLuminance, other.relativeLuminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }
}

public enum SyntaxTokenKind: Equatable, Sendable {
    case plain
    case comment
    case string
    case annotation
    case number
    case keyword
}

public struct HighlightedTokenSpan: Equatable, Sendable {
    public var text: String
    public var kind: SyntaxTokenKind
    public var color: RGBAColor
    public var isBold: Bool

    public init(text: String, kind: SyntaxTokenKind, color: RGBAColor, isBold: Bool = false) {
        self.text = text
        self.kind = kind
        self.color = color
        self.isBold = isBold
    }
}

public enum CodeSyntaxHighlighter {
    public static let darkSurfaceBackground = RGBAColor(hex: 0x161B22)
    public static let lightSurfaceBackground = RGBAColor(hex: 0xF3F5F8)

    private static let commonKeywords: Set<String> = [
        "fun", "val", "var", "class", "object", "interface", "data", "sealed", "enum",
        "when", "if", "else", "for", "while", "return", "suspend", "override", "private",
        "public", "internal", "import", "package", "try", "catch", "finally", "throw",
        "null", "true", "false", "def", "async", "await", "from", "with", "as", "lambda",
        "None", "True", "False", "const", "let", "function", "export", "default", "type",
        "struct", "impl", "fn", "pub", "mut", "match", "use", "func", "actor", "guard",
        "protocol", "extension", "throws", "nil", "SELECT", "FROM", "WHERE", "INSERT",
        "UPDATE", "DELETE", "JOIN", "CREATE", "TABLE", "ORDER", "BY"
    ]

    private static let tokenPattern =
        #"(\/\/[^\n]*|#[^\n]*|--[^\n]*|\/\*[\s\S]*?\*\/)"# +
        #"|("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`)"# +
        #"|(@[A-Za-z_][A-Za-z0-9_]*)"# +
        #"|\b(\d+(?:\.\d+)?)\b|\b([A-Za-z_][A-Za-z0-9_]*)\b"#

    public static func paletteColor(for kind: SyntaxTokenKind, darkTheme: Bool) -> RGBAColor {
        // Alle Farben erfüllen nachweislich >= 4.5:1 Kontrast auf darkSurfaceBackground (#161B22) bzw. lightSurfaceBackground (#F3F5F8)
        switch kind {
        case .plain:
            return darkTheme ? RGBAColor(hex: 0xE6EDF3) : RGBAColor(hex: 0x1B1F24)
        case .comment:
            return darkTheme ? RGBAColor(hex: 0xA8B6C4) : RGBAColor(hex: 0x45535E)
        case .string:
            return darkTheme ? RGBAColor(hex: 0xA5D6A7) : RGBAColor(hex: 0x1B5E20)
        case .keyword:
            return darkTheme ? RGBAColor(hex: 0x82B1FF) : RGBAColor(hex: 0x0D47A1)
        case .annotation:
            return darkTheme ? RGBAColor(hex: 0xFFD54F) : RGBAColor(hex: 0x8C3D00)
        case .number:
            return darkTheme ? RGBAColor(hex: 0xCE93D8) : RGBAColor(hex: 0x6A1B9A)
        }
    }

    public static func highlight(_ source: String, darkTheme: Bool) -> [HighlightedTokenSpan] {
        guard !source.isEmpty,
              let regex = try? NSRegularExpression(pattern: tokenPattern, options: []) else {
            return source.isEmpty ? [] : [
                HighlightedTokenSpan(text: source, kind: .plain, color: paletteColor(for: .plain, darkTheme: darkTheme))
            ]
        }

        let nsRange = NSRange(source.startIndex..<source.endIndex, in: source)
        let matches = regex.matches(in: source, options: [], range: nsRange)
        var spans: [HighlightedTokenSpan] = []
        var cursor = source.startIndex

        for match in matches {
            guard let fullRange = Range(match.range, in: source) else { continue }
            if cursor < fullRange.lowerBound {
                spans.append(
                    HighlightedTokenSpan(
                        text: String(source[cursor..<fullRange.lowerBound]),
                        kind: .plain,
                        color: paletteColor(for: .plain, darkTheme: darkTheme)
                    )
                )
            }

            let tokenText = String(source[fullRange])
            let kind: SyntaxTokenKind
            if match.range(at: 1).location != NSNotFound {
                kind = .comment
            } else if match.range(at: 2).location != NSNotFound {
                kind = .string
            } else if match.range(at: 3).location != NSNotFound {
                kind = .annotation
            } else if match.range(at: 4).location != NSNotFound {
                kind = .number
            } else if match.range(at: 5).location != NSNotFound, commonKeywords.contains(tokenText) {
                kind = .keyword
            } else {
                kind = .plain
            }

            spans.append(
                HighlightedTokenSpan(
                    text: tokenText,
                    kind: kind,
                    color: paletteColor(for: kind, darkTheme: darkTheme),
                    isBold: kind == .keyword
                )
            )
            cursor = fullRange.upperBound
        }

        if cursor < source.endIndex {
            spans.append(
                HighlightedTokenSpan(
                    text: String(source[cursor..<source.endIndex]),
                    kind: .plain,
                    color: paletteColor(for: .plain, darkTheme: darkTheme)
                )
            )
        }
        return spans
    }
}

// MARK: - 3. LaTeX Math AST Parser & VoiceOver Accessibility Describer

public indirect enum MathAst: Equatable, Sendable {
    case sequence([MathAst])
    case symbol(value: String, italic: Bool = false, bold: Bool = false)
    case fraction(numerator: MathAst, denominator: MathAst)
    case radical(degree: MathAst?, radicand: MathAst)
    case scripted(base: MathAst, sup: MathAst?, sub: MathAst?)
    case bigOperator(symbol: String, lower: MathAst?, upper: MathAst?)
    case matrixBlock(leftDelim: String, rightDelim: String, rows: [[MathAst]])
    case overbar(MathAst)
}

public enum LatexFormulaParser {
    private static let symbolMap: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ",
        "varepsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ", "iota": "ι",
        "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ",
        "pi": "π", "rho": "ρ", "sigma": "σ", "tau": "τ", "phi": "φ",
        "varphi": "ϕ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ",
        "Pi": "Π", "Sigma": "Σ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        "pm": "±", "mp": "∓", "times": "×", "div": "÷", "cdot": "·",
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠",
        "approx": "≈", "equiv": "≡", "sim": "∼", "propto": "∝",
        "infty": "∞", "partial": "∂", "nabla": "∇", "emptyset": "∅",
        "in": "∈", "notin": "∉", "subset": "⊂", "subseteq": "⊆",
        "cup": "∪", "cap": "∩", "forall": "∀", "exists": "∃",
        "rightarrow": "→", "to": "→", "leftarrow": "←", "leftrightarrow": "↔",
        "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔", "iff": "⇔",
        "mapsto": "↦", "dots": "…", "ldots": "…", "cdots": "⋯",
        "sin": "sin", "cos": "cos", "tan": "tan", "log": "log", "ln": "ln",
        "exp": "exp", "max": "max", "min": "min", "det": "det",
        "quad": "  ", "qquad": "    ", ",": " ", ";": " ", "{": "{", "}": "}"
    ]

    private static let bigOps: [String: String] = [
        "sum": "∑", "prod": "∏", "int": "∫", "oint": "∮", "lim": "lim"
    ]

    public static func parse(_ latex: String) -> MathAst {
        var reader = FormulaReader(latex.trimmingCharacters(in: .whitespacesAndNewlines))
        return reader.readSequence(stopChars: [])
    }

    /// Erzeugt eine zusammenhängende deutsche Vorlesebeschreibung für VoiceOver (BITV 2.0 / EN 301 549).
    public static func describeForVoiceOver(_ ast: MathAst) -> String {
        switch ast {
        case .sequence(let items):
            return items.map(describeForVoiceOver).filter { !$0.isEmpty }.joined(separator: " ")
        case .symbol(let value, _, _):
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            return trimmed
        case .fraction(let num, let den):
            return "Bruch aus Zähler \(describeForVoiceOver(num)) und Nenner \(describeForVoiceOver(den))"
        case .radical(let degree, let rad):
            if let degree {
                return "\(describeForVoiceOver(degree))-te Wurzel aus \(describeForVoiceOver(rad))"
            }
            return "Quadratwurzel aus \(describeForVoiceOver(rad))"
        case .scripted(let base, let sup, let sub):
            var parts = [describeForVoiceOver(base)]
            if let sub { parts.append("Index \(describeForVoiceOver(sub))") }
            if let sup { parts.append("hoch \(describeForVoiceOver(sup))") }
            return parts.joined(separator: " ")
        case .bigOperator(let sym, let lower, let upper):
            let spokenOp: String
            switch sym {
            case "∑": spokenOp = "Summe"
            case "∏": spokenOp = "Produkt"
            case "∫", "∮": spokenOp = "Integral"
            case "lim": spokenOp = "Grenzwert"
            default: spokenOp = sym
            }
            var parts = [spokenOp]
            if let lower { parts.append("von \(describeForVoiceOver(lower))") }
            if let upper { parts.append("bis \(describeForVoiceOver(upper))") }
            return parts.joined(separator: " ")
        case .matrixBlock(_, _, let rows):
            let rowCount = rows.count
            let colCount = rows.first?.count ?? 0
            let describedRows = rows.enumerated().map { idx, row in
                "Zeile \(idx + 1): " + row.map(describeForVoiceOver).joined(separator: ", ")
            }.joined(separator: "; ")
            return "\(rowCount) mal \(colCount) Matrix: \(describedRows)"
        case .overbar(let inner):
            return "\(describeForVoiceOver(inner)) quer"
        }
    }

    private struct FormulaReader {
        private let chars: [Character]
        private var pos: Int = 0

        init(_ source: String) {
            self.chars = Array(source)
        }

        mutating func readSequence(stopChars: Set<Character>) -> MathAst {
            var nodes: [MathAst] = []
            while pos < chars.count {
                skipSpaces()
                if pos >= chars.count || stopChars.contains(chars[pos]) { break }
                if startsWith("\\end{") { break }
                nodes.append(readScriptedAtom())
            }
            switch nodes.count {
            case 0: return .symbol(value: "")
            case 1: return nodes[0]
            default: return .sequence(nodes)
            }
        }

        private mutating func readScriptedAtom() -> MathAst {
            let base = readAtom()
            var sup: MathAst?
            var sub: MathAst?

            while pos < chars.count {
                skipSpaces()
                if pos < chars.count && chars[pos] == "^" {
                    pos += 1
                    sup = readArgument()
                } else if pos < chars.count && chars[pos] == "_" {
                    pos += 1
                    sub = readArgument()
                } else {
                    break
                }
            }

            if case .bigOperator(let sym, _, _) = base, sup != nil || sub != nil {
                return .bigOperator(symbol: sym, lower: sub, upper: sup)
            }
            if sup != nil || sub != nil {
                return .scripted(base: base, sup: sup, sub: sub)
            }
            return base
        }

        private mutating func readArgument() -> MathAst {
            skipSpaces()
            guard pos < chars.count else { return .symbol(value: "") }
            if chars[pos] == "{" {
                pos += 1
                let inner = readSequence(stopChars: ["}"])
                if pos < chars.count && chars[pos] == "}" { pos += 1 }
                return inner
            }
            return readAtom()
        }

        private mutating func readAtom() -> MathAst {
            skipSpaces()
            guard pos < chars.count else { return .symbol(value: "") }
            let ch = chars[pos]

            if ch == "{" {
                pos += 1
                let inner = readSequence(stopChars: ["}"])
                if pos < chars.count && chars[pos] == "}" { pos += 1 }
                return inner
            }

            if ch == "\\" {
                pos += 1
                return readCommand()
            }

            pos += 1
            let isLetter = ch.isLetter
            return .symbol(value: String(ch), italic: isLetter)
        }

        private mutating func readCommand() -> MathAst {
            guard pos < chars.count else { return .symbol(value: "") }
            if !chars[pos].isLetter {
                let sym = String(chars[pos])
                pos += 1
                return .symbol(value: LatexFormulaParser.symbolMap[sym] ?? sym)
            }

            var cmd = ""
            while pos < chars.count && chars[pos].isLetter {
                cmd.append(chars[pos])
                pos += 1
            }

            switch cmd {
            case "frac", "dfrac", "tfrac":
                let num = readArgument()
                let den = readArgument()
                return .fraction(numerator: num, denominator: den)

            case "sqrt":
                skipSpaces()
                var degree: MathAst?
                if pos < chars.count && chars[pos] == "[" {
                    pos += 1
                    degree = readSequence(stopChars: ["]"])
                    if pos < chars.count && chars[pos] == "]" { pos += 1 }
                }
                let rad = readArgument()
                return .radical(degree: degree, radicand: rad)

            case "overline", "bar":
                return .overbar(readArgument())

            case "hat":
                let inner = readArgument()
                return .scripted(base: inner, sup: .symbol(value: "ˆ"), sub: nil)

            case "mathbf", "textbf":
                let inner = readPlainArgumentString()
                return .symbol(value: inner, bold: true)

            case "text", "mathrm", "operatorname":
                let inner = readPlainArgumentString()
                return .symbol(value: inner)

            case "left", "right":
                skipSpaces()
                guard pos < chars.count else { return .symbol(value: "") }
                if chars[pos] == "\\" {
                    pos += 1
                    if pos < chars.count {
                        let d = String(chars[pos])
                        pos += 1
                        return .symbol(value: d)
                    }
                }
                let delim = chars[pos]
                pos += 1
                return delim == "." ? .symbol(value: "") : .symbol(value: String(delim))

            case "begin":
                let env = readPlainArgumentString()
                return readEnvironment(env)

            default:
                if let big = LatexFormulaParser.bigOps[cmd] {
                    return .bigOperator(symbol: big, lower: nil, upper: nil)
                }
                if let mapped = LatexFormulaParser.symbolMap[cmd] {
                    return .symbol(value: mapped)
                }
                return .symbol(value: cmd)
            }
        }

        private mutating func readEnvironment(_ envName: String) -> MathAst {
            let (leftDelim, rightDelim): (String, String)
            switch envName {
            case "pmatrix": (leftDelim, rightDelim) = ("(", ")")
            case "bmatrix": (leftDelim, rightDelim) = ("[", "]")
            case "Bmatrix": (leftDelim, rightDelim) = ("{", "}")
            case "vmatrix": (leftDelim, rightDelim) = ("|", "|")
            default: (leftDelim, rightDelim) = ("", "")
            }

            var rows: [[MathAst]] = []
            var currentRow: [MathAst] = []

            while pos < chars.count {
                if startsWith("\\end{\(envName)}") {
                    pos += "\\end{\(envName)}".count
                    break
                }
                let cell = readSequence(stopChars: ["&", "\\"])
                currentRow.append(cell)

                if pos < chars.count && chars[pos] == "&" {
                    pos += 1
                } else if startsWith("\\\\") {
                    pos += 2
                    rows.append(currentRow)
                    currentRow = []
                } else if startsWith("\\end{") {
                    continue
                } else if pos < chars.count {
                    pos += 1
                }
            }
            if !currentRow.isEmpty {
                rows.append(currentRow)
            }
            return .matrixBlock(leftDelim: leftDelim, rightDelim: rightDelim, rows: rows)
        }

        private mutating func readPlainArgumentString() -> String {
            skipSpaces()
            guard pos < chars.count, chars[pos] == "{" else { return "" }
            pos += 1
            var out = ""
            while pos < chars.count && chars[pos] != "}" {
                out.append(chars[pos])
                pos += 1
            }
            if pos < chars.count && chars[pos] == "}" { pos += 1 }
            return out
        }

        private mutating func skipSpaces() {
            while pos < chars.count && chars[pos].isWhitespace {
                pos += 1
            }
        }

        private func startsWith(_ prefix: String) -> Bool {
            let pChars = Array(prefix)
            guard pos + pChars.count <= chars.count else { return false }
            for idx in 0..<pChars.count where chars[pos + idx] != pChars[idx] {
                return false
            }
            return true
        }
    }
}

// MARK: - 4. WebView-free Rich Markdown & Inline Math Parser

public enum MarkdownInlineSegment: Equatable, Sendable {
    case text(String)
    case inlineMath(String)
}

public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case codeBlock(language: String, code: String)
    case mathBlock(latex: String)
    case blockquote(text: String)
    case table(headers: [String], rows: [[String]])
    case bulletList(items: [String])
    case orderedList(items: [String])
    case thematicBreak
    case paragraph(segments: [MarkdownInlineSegment])
}

public enum RichMarkdownParser {
    public static func parseBlocks(_ markdown: String) -> [MarkdownBlock] {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var idx = 0

        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                idx += 1
                continue
            }

            // Fenced code block ```lang
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                idx += 1
                var codeLines: [String] = []
                while idx < lines.count && !lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[idx])
                    idx += 1
                }
                if idx < lines.count { idx += 1 }
                blocks.append(.codeBlock(language: lang, code: codeLines.joined(separator: "\n")))
                continue
            }

            // Display math block $$ ... $$ or \[ ... \]
            if trimmed.hasPrefix("$$") || trimmed.hasPrefix("\\[") {
                let closeMarker = trimmed.hasPrefix("$$") ? "$$" : "\\]"
                let startRemainder = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !startRemainder.isEmpty && startRemainder.hasSuffix(closeMarker) && startRemainder.count > 2 {
                    let inner = String(startRemainder.dropLast(2)).trimmingCharacters(in: .whitespaces)
                    blocks.append(.mathBlock(latex: inner))
                    idx += 1
                    continue
                }
                idx += 1
                var mathLines: [String] = startRemainder.isEmpty ? [] : [startRemainder]
                while idx < lines.count {
                    let cur = lines[idx].trimmingCharacters(in: .whitespaces)
                    if cur.hasSuffix(closeMarker) {
                        let beforeClose = String(cur.dropLast(2)).trimmingCharacters(in: .whitespaces)
                        if !beforeClose.isEmpty { mathLines.append(beforeClose) }
                        idx += 1
                        break
                    }
                    mathLines.append(lines[idx])
                    idx += 1
                }
                blocks.append(.mathBlock(latex: mathLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)))
                continue
            }

            // Thematic break
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.thematicBreak)
                idx += 1
                continue
            }

            // Heading # .. ######
            if let (level, headingText) = parseHeading(trimmed) {
                blocks.append(.heading(level: level, text: headingText))
                idx += 1
                continue
            }

            // GFM Table
            if trimmed.contains("|"),
               idx + 1 < lines.count,
               isTableSeparatorLine(lines[idx + 1]) {
                let headers = splitTableCells(trimmed)
                idx += 2
                var rows: [[String]] = []
                while idx < lines.count {
                    let rowTrim = lines[idx].trimmingCharacters(in: .whitespaces)
                    guard rowTrim.contains("|") && !rowTrim.isEmpty else { break }
                    rows.append(splitTableCells(rowTrim))
                    idx += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while idx < lines.count {
                    let qTrim = lines[idx].trimmingCharacters(in: .whitespaces)
                    guard qTrim.hasPrefix(">") else { break }
                    quoteLines.append(String(qTrim.dropFirst()).trimmingCharacters(in: .whitespaces))
                    idx += 1
                }
                blocks.append(.blockquote(text: quoteLines.joined(separator: "\n")))
                continue
            }

            // Bullet list
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                var items: [String] = []
                while idx < lines.count {
                    let bTrim = lines[idx].trimmingCharacters(in: .whitespaces)
                    guard bTrim.hasPrefix("- ") || bTrim.hasPrefix("* ") || bTrim.hasPrefix("+ ") else { break }
                    items.append(String(bTrim.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                    idx += 1
                }
                blocks.append(.bulletList(items: items))
                continue
            }

            // Ordered list
            if let firstItem = parseOrderedListItem(trimmed) {
                var items: [String] = [firstItem]
                idx += 1
                while idx < lines.count, let nextItem = parseOrderedListItem(lines[idx].trimmingCharacters(in: .whitespaces)) {
                    items.append(nextItem)
                    idx += 1
                }
                blocks.append(.orderedList(items: items))
                continue
            }

            // Paragraph
            var paraLines: [String] = []
            while idx < lines.count {
                let pTrim = lines[idx].trimmingCharacters(in: .whitespaces)
                if pTrim.isEmpty || pTrim.hasPrefix("```") || pTrim.hasPrefix("$$") || pTrim.hasPrefix("\\[")
                    || pTrim.hasPrefix("#") || pTrim.hasPrefix(">") || pTrim == "---"
                    || pTrim.hasPrefix("- ") || pTrim.hasPrefix("* ") || parseOrderedListItem(pTrim) != nil {
                    break
                }
                paraLines.append(lines[idx])
                idx += 1
            }
            let paragraphText = paraLines.joined(separator: "\n")
            blocks.append(.paragraph(segments: parseInlineSegments(paragraphText)))
        }
        return blocks
    }

    public static func parseInlineSegments(_ text: String) -> [MarkdownInlineSegment] {
        var segments: [MarkdownInlineSegment] = []
        var buffer = ""
        let chars = Array(text)
        var idx = 0

        while idx < chars.count {
            // \( ... \) inline math
            if idx + 1 < chars.count && chars[idx] == "\\" && chars[idx + 1] == "(" {
                if let closeIdx = findSequence("\\)", in: chars, from: idx + 2) {
                    if !buffer.isEmpty {
                        segments.append(.text(buffer))
                        buffer = ""
                    }
                    let math = String(chars[(idx + 2)..<closeIdx]).trimmingCharacters(in: .whitespaces)
                    segments.append(.inlineMath(math))
                    idx = closeIdx + 2
                    continue
                }
            }
            // $ ... $ inline math (exclude $$ and prices like $100 without closing $)
            if chars[idx] == "$" && (idx == 0 || chars[idx - 1] != "\\") {
                if idx + 1 < chars.count && chars[idx + 1] != "$" && !chars[idx + 1].isWhitespace {
                    if let closeIdx = findSingleDollarClose(in: chars, from: idx + 1) {
                        if !buffer.isEmpty {
                            segments.append(.text(buffer))
                            buffer = ""
                        }
                        let math = String(chars[(idx + 1)..<closeIdx])
                        segments.append(.inlineMath(math))
                        idx = closeIdx + 1
                        continue
                    }
                }
            }
            buffer.append(chars[idx])
            idx += 1
        }

        if !buffer.isEmpty {
            segments.append(.text(buffer))
        }
        return segments
    }

    private static func parseHeading(_ line: String) -> (Int, String)? {
        var level = 0
        for ch in line {
            if ch == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level),
              line.count > level,
              line[line.index(line.startIndex, offsetBy: level)] == " " else {
            return nil
        }
        let text = String(line.dropFirst(level + 1)).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (level, text)
    }

    private static func parseOrderedListItem(_ line: String) -> String? {
        guard let dotIdx = line.firstIndex(of: "."), dotIdx > line.startIndex else { return nil }
        let prefix = line[..<dotIdx]
        guard prefix.allSatisfy(\.isNumber) else { return nil }
        let afterDot = line.index(after: dotIdx)
        guard afterDot < line.endIndex, line[afterDot] == " " else { return nil }
        return String(line[line.index(after: afterDot)...]).trimmingCharacters(in: .whitespaces)
    }

    private static func isTableSeparatorLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") && trimmed.contains("-") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: ")
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func splitTableCells(_ line: String) -> [String] {
        var working = line.trimmingCharacters(in: .whitespaces)
        if working.hasPrefix("|") { working.removeFirst() }
        if working.hasSuffix("|") { working.removeLast() }
        return working.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func findSequence(_ needle: String, in chars: [Character], from start: Int) -> Int? {
        let nChars = Array(needle)
        guard start + nChars.count <= chars.count else { return nil }
        for idx in start...(chars.count - nChars.count) {
            var matched = true
            for offset in 0..<nChars.count where chars[idx + offset] != nChars[offset] {
                matched = false
                break
            }
            if matched { return idx }
        }
        return nil
    }

    private static func findSingleDollarClose(in chars: [Character], from start: Int) -> Int? {
        for idx in start..<chars.count {
            if chars[idx] == "\n" { return nil }
            if chars[idx] == "$" && chars[idx - 1] != "\\" && !chars[idx - 1].isWhitespace {
                return idx
            }
        }
        return nil
    }
}
