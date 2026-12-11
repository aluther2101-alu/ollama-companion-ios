#if os(iOS)
import OllamaCompanionCore
import SwiftUI

public extension View {
    /// BITV 2.0 / WCAG 2.2 AA: Erzwingt eine Mindest-Touchfläche von `48x48 pt` auf interaktiven Elementen.
    nonisolated func accessibleMinTouchTarget() -> some View {
        self
            .frame(minWidth: 48, minHeight: 48)
            .contentShape(Rectangle())
    }
}

// MARK: - Native LaTeX Formula SwiftUI Renderer (mit zusammengefasster VoiceOver-Semantik)

public struct LatexMathView: View {
    public let latex: String
    public let isDisplayBlock: Bool

    public init(latex: String, isDisplayBlock: Bool = false) {
        self.latex = latex
        self.isDisplayBlock = isDisplayBlock
    }

    public var body: some View {
        let ast = LatexFormulaParser.parse(latex)
        let spokenSummary = LatexFormulaParser.describeForVoiceOver(ast)

        Group {
            if isDisplayBlock {
                ScrollView(.horizontal, showsIndicators: false) {
                    MathAstNodeView(ast: ast, fontSize: 18)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(uiColor: .secondarySystemBackground))
                )
            } else {
                MathAstNodeView(ast: ast, fontSize: 16)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Mathematische Formel: \(spokenSummary)")
    }
}

private struct MathAstNodeView: View {
    let ast: MathAst
    let fontSize: CGFloat

    var body: some View {
        switch ast {
        case .sequence(let items):
            HStack(alignment: .center, spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, node in
                    MathAstNodeView(ast: node, fontSize: fontSize)
                }
            }

        case .symbol(let value, let italic, let bold):
            Text(value)
                .font(.system(size: fontSize, weight: bold ? .bold : .regular, design: .serif))
                .italic(italic)

        case .fraction(let num, let den):
            VStack(spacing: 2) {
                MathAstNodeView(ast: num, fontSize: max(12, fontSize * 0.88))
                Rectangle()
                    .fill(Color.primary)
                    .frame(height: 1.2)
                MathAstNodeView(ast: den, fontSize: max(12, fontSize * 0.88))
            }
            .fixedSize()

        case .radical(let degree, let rad):
            HStack(alignment: .top, spacing: 1) {
                if let degree {
                    MathAstNodeView(ast: degree, fontSize: max(10, fontSize * 0.65))
                        .offset(y: -2)
                }
                Text("√")
                    .font(.system(size: fontSize * 1.15, weight: .regular, design: .serif))
                MathAstNodeView(ast: rad, fontSize: fontSize)
                    .padding(.top, 2)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(Color.primary)
                            .frame(height: 1.1)
                    }
            }

        case .scripted(let base, let sup, let sub):
            HStack(alignment: .center, spacing: 1) {
                MathAstNodeView(ast: base, fontSize: fontSize)
                VStack(alignment: .leading, spacing: 0) {
                    if let sup {
                        MathAstNodeView(ast: sup, fontSize: max(10, fontSize * 0.68))
                    }
                    if let sub {
                        MathAstNodeView(ast: sub, fontSize: max(10, fontSize * 0.68))
                    }
                }
            }

        case .bigOperator(let symbol, let lower, let upper):
            VStack(spacing: 1) {
                if let upper {
                    MathAstNodeView(ast: upper, fontSize: max(10, fontSize * 0.68))
                }
                Text(symbol)
                    .font(.system(size: fontSize * 1.35, weight: .regular, design: .serif))
                if let lower {
                    MathAstNodeView(ast: lower, fontSize: max(10, fontSize * 0.68))
                }
            }

        case .matrixBlock(let leftDelim, let rightDelim, let rows):
            HStack(alignment: .center, spacing: 4) {
                if !leftDelim.isEmpty {
                    Text(leftDelim)
                        .font(.system(size: fontSize * 1.4, design: .serif))
                }
                Grid(horizontalSpacing: 10, verticalSpacing: 4) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                MathAstNodeView(ast: cell, fontSize: max(12, fontSize * 0.9))
                            }
                        }
                    }
                }
                if !rightDelim.isEmpty {
                    Text(rightDelim)
                        .font(.system(size: fontSize * 1.4, design: .serif))
                }
            }

        case .overbar(let inner):
            MathAstNodeView(ast: inner, fontSize: fontSize)
                .padding(.top, 2)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.primary)
                        .frame(height: 1.1)
                }
        }
    }
}

// MARK: - WCAG 2.2 AA Highlighted Code Block Card

public struct CodeBlockCardView: View {
    public let language: String
    public let code: String

    @Environment(\.colorScheme) private var colorScheme
    @State private var copiedFeedback = false

    public init(language: String, code: String) {
        self.language = language
        self.code = code
    }

    public var body: some View {
        let isDark = (colorScheme == .dark)
        let bgRgb = isDark ? CodeSyntaxHighlighter.darkSurfaceBackground : CodeSyntaxHighlighter.lightSurfaceBackground
        let cardBg = Color(
            red: Double(bgRgb.red) / 255.0,
            green: Double(bgRgb.green) / 255.0,
            blue: Double(bgRgb.blue) / 255.0
        )

        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    SensitivePasteboard.copyText(code)
                    copiedFeedback = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        copiedFeedback = false
                    }
                } label: {
                    Label(
                        copiedFeedback ? "Kopiert" : "Kopieren",
                        systemImage: copiedFeedback ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .accessibleMinTouchTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copiedFeedback ? "Code in Zwischenablage kopiert" : "Codeabschnitt kopieren")
                .accessibilityHint("Kopiert den Code lokal mit automatischer Ablaufzeit")
            }
            .padding(.horizontal, 12)
            .background(Color.primary.opacity(0.05))

            ScrollView(.horizontal, showsIndicators: true) {
                Text(buildHighlightedAttributedString(code: code, darkTheme: isDark))
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(cardBg))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }

    private func buildHighlightedAttributedString(code: String, darkTheme: Bool) -> AttributedString {
        let spans = CodeSyntaxHighlighter.highlight(code, darkTheme: darkTheme)
        var result = AttributedString()
        for span in spans {
            var attr = AttributedString(span.text)
            attr.foregroundColor = Color(
                red: Double(span.color.red) / 255.0,
                green: Double(span.color.green) / 255.0,
                blue: Double(span.color.blue) / 255.0
            )
            if span.isBold {
                attr.inlinePresentationIntent = .stronglyEmphasized
            }
            result.append(attr)
        }
        return result
    }
}

// MARK: - WebView-free Rich Markdown Content View

public struct RichMarkdownView: View {
    public let markdown: String

    public init(markdown: String) {
        self.markdown = markdown
    }

    public var body: some View {
        let blocks = RichMarkdownParser.parseBlocks(markdown)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                renderBlock(block)
            }
        }
    }

    @ViewBuilder
    private func renderBlock(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inlineMarkdownAttributed(text))
                .font(headingFont(for: level))
                .accessibilityAddTraits(.isHeader)

        case .codeBlock(let language, let code):
            CodeBlockCardView(language: language, code: code)

        case .mathBlock(let latex):
            LatexMathView(latex: latex, isDisplayBlock: true)

        case .blockquote(let text):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor)
                    .frame(width: 4)
                Text(inlineMarkdownAttributed(text))
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)

        case .table(let headers, let rows):
            ScrollView(.horizontal, showsIndicators: true) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                            Text(inlineMarkdownAttributed(header))
                                .font(.subheadline.weight(.bold))
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                    Divider()
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(inlineMarkdownAttributed(cell))
                                    .font(.subheadline)
                            }
                        }
                    }
                }
                .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .secondarySystemBackground)))

        case .bulletList(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                            .font(.body.weight(.bold))
                            .accessibilityHidden(true)
                        Text(inlineMarkdownAttributed(item))
                            .font(.body)
                    }
                }
            }

        case .orderedList(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(idx + 1).")
                            .font(.body.monospacedDigit().weight(.semibold))
                        Text(inlineMarkdownAttributed(item))
                            .font(.body)
                    }
                }
            }

        case .thematicBreak:
            Divider()

        case .paragraph(let segments):
            if segments.count == 1, case .text(let plain) = segments[0] {
                Text(inlineMarkdownAttributed(plain))
                    .font(.body)
                    .textSelection(.enabled)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                        switch seg {
                        case .text(let txt):
                            Text(inlineMarkdownAttributed(txt))
                                .font(.body)
                                .textSelection(.enabled)
                        case .inlineMath(let latex):
                            LatexMathView(latex: latex, isDisplayBlock: false)
                        }
                    }
                }
            }
        }
    }

    private func headingFont(for level: Int) -> Font {
        switch level {
        case 1: return .title2.weight(.bold)
        case 2: return .title3.weight(.bold)
        case 3: return .headline.weight(.semibold)
        default: return .subheadline.weight(.semibold)
        }
    }

    private func inlineMarkdownAttributed(_ raw: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let parsed = try? AttributedString(markdown: raw, options: options) {
            return parsed
        }
        return AttributedString(raw)
    }
}
#endif
