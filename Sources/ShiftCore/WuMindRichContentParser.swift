import Foundation

/// Pure-Swift rich content parser for WUMIND flagship answers:
/// - Splits Markdown responses into prose, fenced code blocks, Mermaid diagrams, and display LaTeX math (`$$...$$`, `\[...\]`).
/// - Formats inline LaTeX math (`$...$`, `\(...\)`) into clean Unicode mathematical typography while never breaking currency (`¥100`, `$100`).
/// - Parses Mermaid `flowchart` / `graph`, `sequenceDiagram`, and `pie` charts into structured ASTs for native 60 FPS SwiftUI Canvas rendering.
public enum WuMindRichContentParser {
    public enum Segment: Equatable, Sendable {
        case prose(String)
        case code(language: String, code: String)
        case displayMath(latex: String, pretty: String)
        case mermaid(source: String, diagram: WuMindMermaidDiagram)
        case table(headers: [String], rows: [[String]])
    }

    public static func splitSegments(_ markdown: String) -> [Segment] {
        let lines = markdown.components(separatedBy: "\n")
        var segments: [Segment] = []
        var proseBuffer: [String] = []
        var idx = 0

        func flushProse() {
            guard !proseBuffer.isEmpty else { return }
            let joined = proseBuffer.joined(separator: "\n")
            if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                segments.append(.prose(formatInlineMath(in: joined)))
            }
            proseBuffer.removeAll(keepingCapacity: true)
        }

        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 1. Fenced code block (or ```mermaid diagram)
            if trimmed.hasPrefix("```") {
                flushProse()
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces).lowercased()
                idx += 1
                var body: [String] = []
                while idx < lines.count {
                    let cur = lines[idx]
                    if cur.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        idx += 1
                        break
                    }
                    body.append(cur)
                    idx += 1
                }
                let codeStr = body.joined(separator: "\n")
                if lang == "mermaid" {
                    let parsed = WuMindMermaidParser.parse(codeStr)
                    segments.append(.mermaid(source: codeStr, diagram: parsed))
                } else {
                    segments.append(.code(language: lang, code: codeStr))
                }
                continue
            }

            // 2. Display LaTeX math block: $$ ... $$ (single-line or multi-line) or \[ ... \]
            if trimmed.hasPrefix("$$") {
                if trimmed.count > 4 && trimmed.hasSuffix("$$") {
                    flushProse()
                    let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !inner.isEmpty {
                        segments.append(.displayMath(latex: inner, pretty: WuMindMathFormatter.pretty(inner)))
                    }
                    idx += 1
                    continue
                } else if trimmed == "$$" || trimmed.hasPrefix("$$") {
                    flushProse()
                    var mathLines: [String] = []
                    let firstTail = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    if !firstTail.isEmpty { mathLines.append(firstTail) }
                    idx += 1
                    while idx < lines.count {
                        let curTrim = lines[idx].trimmingCharacters(in: .whitespaces)
                        if curTrim == "$$" || curTrim.hasSuffix("$$") {
                            let head = String(curTrim.dropLast(2)).trimmingCharacters(in: .whitespaces)
                            if !head.isEmpty { mathLines.append(head) }
                            idx += 1
                            break
                        }
                        mathLines.append(lines[idx])
                        idx += 1
                    }
                    let latex = mathLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !latex.isEmpty {
                        segments.append(.displayMath(latex: latex, pretty: WuMindMathFormatter.pretty(latex)))
                    }
                    continue
                }
            }

            if trimmed.hasPrefix("\\[") {
                if trimmed.hasSuffix("\\]") && trimmed.count > 4 {
                    flushProse()
                    let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !inner.isEmpty {
                        segments.append(.displayMath(latex: inner, pretty: WuMindMathFormatter.pretty(inner)))
                    }
                    idx += 1
                    continue
                } else {
                    flushProse()
                    var mathLines: [String] = []
                    let firstTail = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    if !firstTail.isEmpty { mathLines.append(firstTail) }
                    idx += 1
                    while idx < lines.count {
                        let curTrim = lines[idx].trimmingCharacters(in: .whitespaces)
                        if curTrim.hasSuffix("\\]") {
                            let head = String(curTrim.dropLast(2)).trimmingCharacters(in: .whitespaces)
                            if !head.isEmpty { mathLines.append(head) }
                            idx += 1
                            break
                        }
                        mathLines.append(lines[idx])
                        idx += 1
                    }
                    let latex = mathLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !latex.isEmpty {
                        segments.append(.displayMath(latex: latex, pretty: WuMindMathFormatter.pretty(latex)))
                    }
                    continue
                }
            }

            // 3. Markdown GFM Table: header row + delimiter row (| --- | --- |) + body rows
            if idx + 1 < lines.count,
               trimmed.contains("|"),
               isTableSeparatorLine(lines[idx + 1]) {
                let headers = parseTableCells(line).map { formatInlineMath(in: $0) }
                if headers.count >= 2 {
                    flushProse()
                    idx += 2
                    var rows: [[String]] = []
                    while idx < lines.count {
                        let rowTrim = lines[idx].trimmingCharacters(in: .whitespaces)
                        if rowTrim.isEmpty || !rowTrim.contains("|") { break }
                        let cells = parseTableCells(lines[idx]).map { formatInlineMath(in: $0) }
                        if cells.isEmpty { break }
                        var normalized = cells
                        while normalized.count < headers.count { normalized.append("") }
                        rows.append(Array(normalized.prefix(headers.count)))
                        idx += 1
                    }
                    segments.append(.table(headers: headers, rows: rows))
                    continue
                }
            }

            proseBuffer.append(line)
            idx += 1
        }

        flushProse()
        return segments
    }

    private static func isTableSeparatorLine(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|"), trimmed.contains("-") else { return false }
        let cells = parseTableCells(trimmed)
        guard cells.count >= 2 else { return false }
        return cells.allSatisfy { cell in
            let stripped = cell.replacingOccurrences(of: ":", with: "")
                .replacingOccurrences(of: "-", with: "")
                .trimmingCharacters(in: .whitespaces)
            return stripped.isEmpty && cell.contains("-")
        }
    }

    private static func parseTableCells(_ raw: String) -> [String] {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Formats inline LaTeX `\(...\)` and `$...$` outside inline backtick spans without touching currency like `$100`.
    public static func formatInlineMath(in text: String) -> String {
        guard text.contains("$") || text.contains("\\(") else { return text }
        // Split around inline code backticks so code spans remain untouched.
        let parts = text.split(separator: "`", omittingEmptySubsequences: false)
        var rebuilt: [String] = []
        for (i, part) in parts.enumerated() {
            if i % 2 == 1 {
                rebuilt.append("`\(part)`")
            } else {
                var s = String(part)
                s = replaceInlineParenMath(in: s)
                s = replaceInlineDollarMath(in: s)
                rebuilt.append(s)
            }
        }
        return rebuilt.joined()
    }

    private static func replaceInlineParenMath(in input: String) -> String {
        var result = ""
        var cursor = input.startIndex
        while let open = input.range(of: "\\(", range: cursor..<input.endIndex),
              let close = input.range(of: "\\)", range: open.upperBound..<input.endIndex) {
            result += input[cursor..<open.lowerBound]
            let inner = String(input[open.upperBound..<close.lowerBound])
            result += WuMindMathFormatter.pretty(inner)
            cursor = close.upperBound
        }
        result += input[cursor..<input.endIndex]
        return result
    }

    private static func replaceInlineDollarMath(in input: String) -> String {
        let chars = Array(input)
        var out = ""
        var i = 0
        while i < chars.count {
            if chars[i] == "$", (i == 0 || chars[i - 1] != "\\"), (i + 1 < chars.count && chars[i + 1] != "$") {
                // Find matching closing $ on same line
                var j = i + 1
                var foundEnd: Int? = nil
                while j < chars.count {
                    if chars[j] == "\n" { break }
                    if chars[j] == "$" && chars[j - 1] != "\\" {
                        foundEnd = j
                        break
                    }
                    j += 1
                }
                if let end = foundEnd, end > i + 1 {
                    let candidate = String(chars[(i + 1)..<end])
                    // Guard against prose currency like "$100 to $200" (leading/trailing spaces or pure numeric price)
                    let trimmed = candidate.trimmingCharacters(in: .whitespaces)
                    let startsOrEndsWithSpace = candidate.first == " " || candidate.last == " "
                    let looksLikePrice = trimmed.allSatisfy { $0.isNumber || $0 == "." || $0 == "," }
                    if !startsOrEndsWithSpace && !looksLikePrice && !trimmed.isEmpty {
                        out += WuMindMathFormatter.pretty(trimmed)
                        i = end + 1
                        continue
                    }
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }
}

// MARK: - Native LaTeX Mathematical Typography Formatter

public enum WuMindMathFormatter {
    private static let symbolMap: [(String, String)] = [
        // Multi-char operators & relations first
        ("\\Longleftrightarrow", "⟺"), ("\\Longrightarrow", "⟹"), ("\\Longleftarrow", "⟸"),
        ("\\leftrightarrow", "↔"), ("\\Rightarrow", "⇒"), ("\\Leftarrow", "⇐"),
        ("\\rightarrow", "→"), ("\\leftarrow", "←"), ("\\mapsto", "↦"), ("\\to", "→"),
        ("\\leqslant", "≤"), ("\\geqslant", "≥"), ("\\approx", "≈"), ("\\equiv", "≡"),
        ("\\propto", "∝"), ("\\subset", "⊂"), ("\\subseteq", "⊆"), ("\\supset", "⊃"),
        ("\\supseteq", "⊇"), ("\\notin", "∉"), ("\\times", "×"), ("\\cdot", "·"),
        ("\\oplus", "⊕"), ("\\otimes", "⊗"), ("\\infty", "∞"), ("\\partial", "∂"),
        ("\\nabla", "∇"), ("\\forall", "∀"), ("\\exists", "∃"), ("\\emptyset", "∅"),
        ("\\degree", "°"), ("\\angle", "∠"), ("\\perp", "⊥"), ("\\parallel", "∥"),
        ("\\cdots", "⋯"), ("\\ldots", "…"), ("\\dots", "…"), ("\\vdots", "⋮"),
        ("\\lfloor", "⌊"), ("\\rfloor", "⌋"), ("\\lceil", "⌈"), ("\\rceil", "⌉"),
        ("\\langle", "⟨"), ("\\rangle", "⟩"),
        ("\\sum", "∑"), ("\\prod", "∏"), ("\\int", "∫"), ("\\oint", "∮"),
        ("\\neq", "≠"), ("\\ne", "≠"), ("\\leq", "≤"), ("\\le", "≤"),
        ("\\geq", "≥"), ("\\ge", "≥"), ("\\pm", "±"), ("\\mp", "∓"),
        ("\\div", "÷"), ("\\cap", "∩"), ("\\cup", "∪"), ("\\in", "∈"),
        ("\\sim", "∼"), ("\\cong", "≅"), ("\\ll", "≪"), ("\\gg", "≫"),
        // Greek letters (uppercase & lowercase)
        ("\\Gamma", "Γ"), ("\\Delta", "Δ"), ("\\Theta", "Θ"), ("\\Lambda", "Λ"),
        ("\\Xi", "Ξ"), ("\\Pi", "Π"), ("\\Sigma", "Σ"), ("\\Phi", "Φ"),
        ("\\Psi", "Ψ"), ("\\Omega", "Ω"),
        ("\\varepsilon", "ε"), ("\\varphi", "φ"), ("\\vartheta", "θ"),
        ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\delta", "δ"),
        ("\\epsilon", "ε"), ("\\zeta", "ζ"), ("\\eta", "η"), ("\\theta", "θ"),
        ("\\iota", "ι"), ("\\kappa", "κ"), ("\\lambda", "λ"), ("\\mu", "μ"),
        ("\\nu", "ν"), ("\\xi", "ξ"), ("\\pi", "π"), ("\\rho", "ρ"),
        ("\\sigma", "σ"), ("\\tau", "τ"), ("\\upsilon", "υ"), ("\\phi", "φ"),
        ("\\chi", "χ"), ("\\psi", "ψ"), ("\\omega", "ω"),
        ("\\mathbb{R}", "ℝ"), ("\\mathbb{N}", "ℕ"), ("\\mathbb{Z}", "ℤ"),
        ("\\mathbb{Q}", "ℚ"), ("\\mathbb{C}", "ℂ"),
        ("\\left", ""), ("\\right", ""), ("\\,", " "), ("\\;", " "), ("\\quad", "  "), ("\\qquad", "    "),
    ]

    private static let superscripts: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
        "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
        "n": "ⁿ", "i": "ⁱ", "x": "ˣ", "y": "ʸ", "k": "ᵏ", "T": "ᵀ"
    ]

    private static let subscripts: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
        "a": "ₐ", "e": "ₑ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ",
        "m": "ₘ", "n": "ₙ", "o": "ₒ", "p": "ₚ", "r": "ᵣ",
        "s": "ₛ", "t": "ₜ", "u": "ᵤ", "v": "ᵥ", "x": "ₓ"
    ]

    public static func pretty(_ rawLatex: String) -> String {
        var s = rawLatex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }

        // Handle \text{...}, \mathrm{...}, \mathbf{...}, \operatorname{...}
        for wrapper in ["\\text", "\\mathrm", "\\mathbf", "\\mathit", "\\mathcal", "\\operatorname"] {
            s = unwrapSingleArg(wrapper, in: s) { $0 }
        }
        // Handle \vec{x} -> x⃗, \hat{x} -> x̂, \bar{x} -> x̄
        s = unwrapSingleArg("\\vec", in: s) { "\($0)\u{20D7}" }
        s = unwrapSingleArg("\\hat", in: s) { "\($0)\u{0302}" }
        s = unwrapSingleArg("\\bar", in: s) { "\($0)\u{0304}" }
        // Handle \sqrt{x} -> √(x)
        s = unwrapSingleArg("\\sqrt", in: s) { inner in
            inner.count <= 2 ? "√\(inner)" : "√(\(inner))"
        }
        // Handle \frac{a}{b} and \dfrac{a}{b}
        s = unwrapTwoArgs("\\dfrac", in: s) { num, den in
            let n = num.count <= 3 ? num : "(\(num))"
            let d = den.count <= 3 ? den : "(\(den))"
            return "\(n)/\(d)"
        }
        s = unwrapTwoArgs("\\frac", in: s) { num, den in
            let n = num.count <= 3 ? num : "(\(num))"
            let d = den.count <= 3 ? den : "(\(den))"
            return "\(n)/\(d)"
        }

        // Replace LaTeX commands with crisp Unicode math symbols
        for (cmd, sym) in symbolMap {
            s = s.replacingOccurrences(of: cmd, with: sym)
        }

        // Convert ^{...} / ^x and _{...} / _x to Unicode superscripts/subscripts where representable
        s = convertScripts(in: s, trigger: "^", table: superscripts)
        s = convertScripts(in: s, trigger: "_", table: subscripts)

        // Clean leftover simple grouping braces and line breaks
        s = s.replacingOccurrences(of: "\\\\", with: "\n")
        s = s.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        while s.contains("  ") {
            s = s.replacingOccurrences(of: "  ", with: " ")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unwrapSingleArg(_ command: String, in input: String, transform: (String) -> String) -> String {
        var s = input
        while let range = s.range(of: command + "{") {
            guard let closeIdx = matchingBrace(in: s, openBrace: s.index(before: range.upperBound)) else { break }
            let inner = String(s[range.upperBound..<closeIdx])
            let replacement = transform(inner)
            s.replaceSubrange(range.lowerBound...closeIdx, with: replacement)
        }
        return s
    }

    private static func unwrapTwoArgs(_ command: String, in input: String, transform: (String, String) -> String) -> String {
        var s = input
        while let range = s.range(of: command + "{") {
            guard let close1 = matchingBrace(in: s, openBrace: s.index(before: range.upperBound)) else { break }
            let after1 = s.index(after: close1)
            guard after1 < s.endIndex, s[after1] == "{",
                  let close2 = matchingBrace(in: s, openBrace: after1) else { break }
            let arg1 = String(s[range.upperBound..<close1])
            let arg2 = String(s[s.index(after: after1)..<close2])
            s.replaceSubrange(range.lowerBound...close2, with: transform(arg1, arg2))
        }
        return s
    }

    private static func matchingBrace(in s: String, openBrace: String.Index) -> String.Index? {
        var depth = 0
        var idx = openBrace
        while idx < s.endIndex {
            let ch = s[idx]
            if ch == "{" { depth += 1 }
            else if ch == "}" {
                depth -= 1
                if depth == 0 { return idx }
            }
            idx = s.index(after: idx)
        }
        return nil
    }

    private static func convertScripts(in input: String, trigger: Character, table: [Character: Character]) -> String {
        let chars = Array(input)
        var out = ""
        var i = 0
        while i < chars.count {
            if chars[i] == trigger, i + 1 < chars.count {
                if chars[i + 1] == "{" {
                    var j = i + 2
                    var depth = 1
                    while j < chars.count && depth > 0 {
                        if chars[j] == "{" { depth += 1 }
                        else if chars[j] == "}" { depth -= 1 }
                        j += 1
                    }
                    if depth == 0 {
                        let inner = Array(chars[(i + 2)..<(j - 1)])
                        if !inner.isEmpty && inner.allSatisfy({ table[$0] != nil }) {
                            out.append(contentsOf: inner.compactMap { table[$0] })
                            i = j
                            continue
                        }
                    }
                } else if let mapped = table[chars[i + 1]] {
                    out.append(mapped)
                    i += 2
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    /// Parses display LaTeX into a 2D structured AST for native SwiftUI math layout.
    /// Malformed or unclosed expressions always fall back gracefully to `.text(pretty(...))`.
    public static func parseStructured(_ rawLatex: String) -> WuMindMathNode {
        let trimmed = rawLatex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .text("") }
        var parser = WuMindMathASTParser(source: trimmed)
        let node = parser.parseDocument()
        if case .text(let t) = node, t.isEmpty {
            return .text(pretty(trimmed))
        }
        return node
    }
}

public indirect enum WuMindMathNode: Equatable, Sendable {
    public enum MatrixKind: String, Equatable, Sendable {
        case plain, paren, bracket, bar, cases
    }

    case text(String)
    case row([WuMindMathNode])
    case lines([[WuMindMathNode]])
    case fraction(numerator: WuMindMathNode, denominator: WuMindMathNode)
    case radical(degree: WuMindMathNode?, radicand: WuMindMathNode)
    case script(base: WuMindMathNode, sub: WuMindMathNode?, sup: WuMindMathNode?)
    case bigOp(symbol: String, lower: WuMindMathNode?, upper: WuMindMathNode?)
    case matrix(kind: MatrixKind, rows: [[WuMindMathNode]])
    case accented(symbol: String, body: WuMindMathNode)
}

private struct WuMindMathASTParser {
    private let chars: [Character]
    private var idx: Int = 0
    private var steps: Int = 0
    private let maxSteps = 20_000

    init(source: String) {
        self.chars = Array(source)
    }

    private static let commandSymbols: [String: String] = [
        "Longleftrightarrow": "⟺", "Longrightarrow": "⟹", "Longleftarrow": "⟸",
        "leftrightarrow": "↔", "Rightarrow": "⇒", "Leftarrow": "⇐",
        "rightarrow": "→", "leftarrow": "←", "mapsto": "↦", "to": "→",
        "leqslant": "≤", "geqslant": "≥", "approx": "≈", "equiv": "≡",
        "propto": "∝", "subset": "⊂", "subseteq": "⊆", "supset": "⊃",
        "supseteq": "⊇", "notin": "∉", "times": "×", "cdot": "·",
        "oplus": "⊕", "otimes": "⊗", "infty": "∞", "partial": "∂",
        "nabla": "∇", "forall": "∀", "exists": "∃", "emptyset": "∅",
        "degree": "°", "angle": "∠", "perp": "⊥", "parallel": "∥",
        "cdots": "⋯", "ldots": "…", "dots": "…", "vdots": "⋮",
        "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉",
        "langle": "⟨", "rangle": "⟩",
        "neq": "≠", "ne": "≠", "leq": "≤", "le": "≤",
        "geq": "≥", "ge": "≥", "pm": "±", "mp": "∓",
        "div": "÷", "cap": "∩", "cup": "∪", "in": "∈",
        "sim": "∼", "cong": "≅", "ll": "≪", "gg": "≫",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ",
        "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Phi": "Φ",
        "Psi": "Ψ", "Omega": "Ω",
        "varepsilon": "ε", "varphi": "φ", "vartheta": "θ",
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ",
        "epsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ",
        "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ",
        "nu": "ν", "xi": "ξ", "pi": "π", "rho": "ρ",
        "sigma": "σ", "tau": "τ", "upsilon": "υ", "phi": "φ",
        "chi": "χ", "psi": "ψ", "omega": "ω",
        "sin": "sin", "cos": "cos", "tan": "tan", "cot": "cot",
        "log": "log", "ln": "ln", "exp": "exp", "max": "max", "min": "min",
        "det": "det", "arg": "arg", "sup": "sup", "inf": "inf",
        "left": "", "right": "", "quad": "  ", "qquad": "    ",
    ]

    private static let bigOperators: [String: String] = [
        "sum": "∑", "prod": "∏", "int": "∫", "oint": "∮", "lim": "lim",
    ]

    mutating func parseDocument() -> WuMindMathNode {
        let lines = parseLines(stopAtEndEnv: nil)
        if lines.isEmpty { return .text("") }
        if lines.count == 1 { return Self.compactRow(lines[0]) }
        return .lines(lines)
    }

    private mutating func parseLines(stopAtEndEnv: String?) -> [[WuMindMathNode]] {
        var lines: [[WuMindMathNode]] = []
        var current: [WuMindMathNode] = []
        while idx < chars.count && steps < maxSteps {
            steps += 1
            if let env = stopAtEndEnv, peekEndEnvironment() == env {
                consumeEndEnvironment(env)
                break
            }
            if chars[idx] == "\\" && idx + 1 < chars.count && chars[idx + 1] == "\\" {
                idx += 2
                skipOptionalRowSpacing()
                lines.append(Self.mergeAdjacentText(current))
                current.removeAll(keepingCapacity: true)
                continue
            }
            if chars[idx] == "}" || chars[idx] == "&" {
                break
            }
            if let node = parseAtomWithScripts(stopAtEndEnv: stopAtEndEnv) {
                current.append(node)
            }
        }
        let merged = Self.mergeAdjacentText(current)
        if !merged.isEmpty {
            lines.append(merged)
        }
        return lines
    }

    private mutating func parseSequenceUntil(_ stopChars: Set<Character>, stopAtEndEnv: String? = nil) -> WuMindMathNode {
        var nodes: [WuMindMathNode] = []
        while idx < chars.count && steps < maxSteps {
            steps += 1
            if let env = stopAtEndEnv, peekEndEnvironment() == env {
                break
            }
            if stopChars.contains(chars[idx]) {
                break
            }
            if chars[idx] == "\\" && idx + 1 < chars.count && chars[idx + 1] == "\\" {
                break
            }
            if let node = parseAtomWithScripts(stopAtEndEnv: stopAtEndEnv) {
                nodes.append(node)
            }
        }
        return Self.compactRow(nodes)
    }

    private mutating func parseAtomWithScripts(stopAtEndEnv: String?) -> WuMindMathNode? {
        skipSpaces()
        guard idx < chars.count else { return nil }
        if chars[idx] == "}" || chars[idx] == "&" { return nil }
        if let env = stopAtEndEnv, peekEndEnvironment() == env { return nil }
        if chars[idx] == "\\" && idx + 1 < chars.count && chars[idx + 1] == "\\" { return nil }

        guard let base = parseAtom(stopAtEndEnv: stopAtEndEnv) else { return nil }

        // Big operators stack limits directly above/below
        var sub: WuMindMathNode? = nil
        var sup: WuMindMathNode? = nil
        while idx < chars.count && steps < maxSteps {
            steps += 1
            let saved = idx
            skipSpaces()
            guard idx < chars.count else { idx = saved; break }
            if chars[idx] == "_" {
                idx += 1
                sub = parseScriptArgument()
            } else if chars[idx] == "^" {
                idx += 1
                sup = parseScriptArgument()
            } else {
                idx = saved
                break
            }
        }

        if sub != nil || sup != nil {
            if case .bigOp(let sym, let existingLower, let existingUpper) = base {
                return .bigOp(symbol: sym, lower: sub ?? existingLower, upper: sup ?? existingUpper)
            }
            return .script(base: base, sub: sub, sup: sup)
        }
        return base
    }

    private mutating func parseAtom(stopAtEndEnv: String?) -> WuMindMathNode? {
        skipSpaces()
        guard idx < chars.count && steps < maxSteps else { return nil }
        steps += 1
        let ch = chars[idx]

        if ch == "{" {
            idx += 1
            let inner = parseSequenceUntil(["}"], stopAtEndEnv: stopAtEndEnv)
            if idx < chars.count && chars[idx] == "}" { idx += 1 }
            return inner
        }

        if ch == "\\" {
            return parseCommand()
        }

        // Plain run of characters
        let start = idx
        while idx < chars.count {
            let c = chars[idx]
            if c == "\\" || c == "{" || c == "}" || c == "^" || c == "_" || c == "&" { break }
            idx += 1
        }
        let raw = String(chars[start..<idx])
        return raw.isEmpty ? nil : .text(raw)
    }

    private mutating func parseScriptArgument() -> WuMindMathNode {
        skipSpaces()
        guard idx < chars.count else { return .text("") }
        if chars[idx] == "{" {
            idx += 1
            let inner = parseSequenceUntil(["}"])
            if idx < chars.count && chars[idx] == "}" { idx += 1 }
            return inner
        }
        if chars[idx] == "\\" {
            return parseCommand() ?? .text("")
        }
        let ch = chars[idx]
        idx += 1
        return .text(String(ch))
    }

    private mutating func parseBracedRawText() -> String? {
        skipSpaces()
        guard idx < chars.count && chars[idx] == "{" else { return nil }
        idx += 1
        let start = idx
        var depth = 1
        while idx < chars.count && depth > 0 {
            if chars[idx] == "{" { depth += 1 }
            else if chars[idx] == "}" { depth -= 1 }
            if depth > 0 { idx += 1 }
        }
        let text = String(chars[start..<idx])
        if idx < chars.count && chars[idx] == "}" { idx += 1 }
        return text
    }

    private mutating func parseRequiredNodeArg() -> WuMindMathNode {
        skipSpaces()
        guard idx < chars.count else { return .text("") }
        if chars[idx] == "{" {
            idx += 1
            let inner = parseSequenceUntil(["}"])
            if idx < chars.count && chars[idx] == "}" { idx += 1 }
            return inner
        }
        return parseAtom(stopAtEndEnv: nil) ?? .text("")
    }

    private mutating func parseOptionalBracketNodeArg() -> WuMindMathNode? {
        let saved = idx
        skipSpaces()
        guard idx < chars.count && chars[idx] == "[" else { idx = saved; return nil }
        idx += 1
        let start = idx
        var depth = 1
        while idx < chars.count && depth > 0 {
            if chars[idx] == "[" { depth += 1 }
            else if chars[idx] == "]" { depth -= 1 }
            if depth > 0 { idx += 1 }
        }
        guard depth == 0 && idx < chars.count && chars[idx] == "]" else {
            idx = saved
            return nil
        }
        let innerStr = String(chars[start..<idx])
        idx += 1
        var subParser = WuMindMathASTParser(source: innerStr)
        return subParser.parseDocument()
    }

    private mutating func parseCommand() -> WuMindMathNode? {
        guard idx < chars.count && chars[idx] == "\\" else { return nil }
        idx += 1
        guard idx < chars.count else { return nil }

        // Single-character escaped symbol / spacing command
        if !chars[idx].isLetter {
            let sym = chars[idx]
            idx += 1
            switch sym {
            case ",", ";", ":", " ": return .text(" ")
            case "!": return nil
            case "{", "}", "%", "$", "&", "#", "_": return .text(String(sym))
            default: return .text(String(sym))
            }
        }

        let start = idx
        while idx < chars.count && chars[idx].isLetter { idx += 1 }
        let cmd = String(chars[start..<idx])

        switch cmd {
        case "frac", "dfrac", "tfrac":
            let num = parseRequiredNodeArg()
            let den = parseRequiredNodeArg()
            return .fraction(numerator: num, denominator: den)
        case "sqrt":
            let deg = parseOptionalBracketNodeArg()
            let rad = parseRequiredNodeArg()
            return .radical(degree: deg, radicand: rad)
        case "vec":
            return .accented(symbol: "→", body: parseRequiredNodeArg())
        case "hat":
            return .accented(symbol: "^", body: parseRequiredNodeArg())
        case "bar", "overline":
            return .accented(symbol: "¯", body: parseRequiredNodeArg())
        case "text", "mathrm", "mathbf", "mathit", "mathcal", "operatorname":
            if let raw = parseBracedRawText() { return .text(raw) }
            return parseRequiredNodeArg()
        case "mathbb":
            let arg = parseBracedRawText() ?? ""
            switch arg {
            case "R": return .text("ℝ")
            case "N": return .text("ℕ")
            case "Z": return .text("ℤ")
            case "Q": return .text("ℚ")
            case "C": return .text("ℂ")
            default: return .text(arg)
            }
        case "begin":
            return parseEnvironment()
        case "end":
            _ = parseBracedRawText()
            return nil
        default:
            if let big = Self.bigOperators[cmd] {
                return .bigOp(symbol: big, lower: nil, upper: nil)
            }
            if let mapped = Self.commandSymbols[cmd] {
                return mapped.isEmpty ? nil : .text(mapped)
            }
            return .text(cmd)
        }
    }

    private mutating func parseEnvironment() -> WuMindMathNode {
        guard let envRaw = parseBracedRawText()?.trimmingCharacters(in: .whitespaces) else {
            return .text("")
        }
        let env = envRaw.lowercased()
        let matrixKind: WuMindMathNode.MatrixKind? = {
            switch env {
            case "matrix": return .plain
            case "pmatrix": return .paren
            case "bmatrix": return .bracket
            case "vmatrix": return .bar
            case "cases": return .cases
            default: return nil
            }
        }()

        if let kind = matrixKind {
            var rows: [[WuMindMathNode]] = []
            var currentRow: [WuMindMathNode] = []
            while idx < chars.count && steps < maxSteps {
                steps += 1
                if peekEndEnvironment() == envRaw {
                    consumeEndEnvironment(envRaw)
                    break
                }
                let rawCell = parseSequenceUntil(["&"], stopAtEndEnv: envRaw)
                let cell: WuMindMathNode = {
                    if case .text(let s) = rawCell {
                        return .text(s.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                    return rawCell
                }()
                currentRow.append(cell)
                skipSpaces()
                if idx < chars.count && chars[idx] == "&" {
                    idx += 1
                    continue
                }
                if idx < chars.count && chars[idx] == "\\" && idx + 1 < chars.count && chars[idx + 1] == "\\" {
                    idx += 2
                    skipOptionalRowSpacing()
                    rows.append(currentRow)
                    currentRow = []
                    continue
                }
                if peekEndEnvironment() == envRaw {
                    consumeEndEnvironment(envRaw)
                    break
                }
                // Guard against stuck loop on unexpected token
                if idx < chars.count { idx += 1 }
            }
            if !currentRow.isEmpty {
                rows.append(currentRow)
            }
            return .matrix(kind: kind, rows: rows)
        }

        // Aligned / equation / gather environments
        let lines = parseLines(stopAtEndEnv: envRaw)
        if lines.isEmpty { return .text("") }
        if lines.count == 1 { return Self.compactRow(lines[0]) }
        return .lines(lines)
    }

    private func peekEndEnvironment() -> String? {
        let prefix = Array("\\end{")
        guard idx + prefix.count < chars.count else { return nil }
        for i in 0..<prefix.count {
            if chars[idx + i] != prefix[i] { return nil }
        }
        var j = idx + prefix.count
        var name = ""
        while j < chars.count && chars[j] != "}" {
            name.append(chars[j])
            j += 1
        }
        guard j < chars.count && chars[j] == "}" else { return nil }
        return name.trimmingCharacters(in: .whitespaces)
    }

    private mutating func consumeEndEnvironment(_ expected: String) {
        if peekEndEnvironment() == expected {
            idx += 5 // "\end{"
            while idx < chars.count && chars[idx] != "}" { idx += 1 }
            if idx < chars.count && chars[idx] == "}" { idx += 1 }
        }
    }

    private mutating func skipOptionalRowSpacing() {
        let saved = idx
        skipSpaces()
        if idx < chars.count && chars[idx] == "[" {
            while idx < chars.count && chars[idx] != "]" { idx += 1 }
            if idx < chars.count && chars[idx] == "]" { idx += 1 }
        } else {
            idx = saved
        }
    }

    private mutating func skipSpaces() {
        while idx < chars.count && chars[idx].isWhitespace { idx += 1 }
    }

    private static func mergeAdjacentText(_ nodes: [WuMindMathNode]) -> [WuMindMathNode] {
        var out: [WuMindMathNode] = []
        for n in nodes {
            if case .text(let t) = n {
                if t.isEmpty { continue }
                if let last = out.last, case .text(let prev) = last {
                    out[out.count - 1] = .text(prev + t)
                } else {
                    out.append(.text(t))
                }
            } else {
                out.append(n)
            }
        }
        return out
    }

    private static func compactRow(_ nodes: [WuMindMathNode]) -> WuMindMathNode {
        let merged = mergeAdjacentText(nodes)
        if merged.isEmpty { return .text("") }
        if merged.count == 1 { return merged[0] }
        return .row(merged)
    }
}

// MARK: - Native Mermaid Diagram AST & Parser

public enum WuMindMermaidDiagram: Equatable, Sendable {
    public enum Direction: String, Equatable, Sendable {
        case topDown = "TD"
        case leftRight = "LR"
    }

    public enum NodeShape: Equatable, Sendable {
        case rect, rounded, diamond, circle
    }

    public struct FlowNode: Identifiable, Equatable, Sendable {
        public let id: String
        public let label: String
        public let shape: NodeShape
        public let layer: Int

        public init(id: String, label: String, shape: NodeShape, layer: Int = 0) {
            self.id = id
            self.label = label
            self.shape = shape
            self.layer = layer
        }
    }

    public struct FlowEdge: Identifiable, Equatable, Sendable {
        public let id: String
        public let from: String
        public let to: String
        public let label: String?
        public let dashed: Bool

        public init(from: String, to: String, label: String? = nil, dashed: Bool = false) {
            self.id = "\(from)->\(to):\(label ?? "")"
            self.from = from
            self.to = to
            self.label = label
            self.dashed = dashed
        }
    }

    public struct SequenceMessage: Identifiable, Equatable, Sendable {
        public let id: Int
        public let from: String
        public let to: String
        public let label: String
        public let dashed: Bool
    }

    public struct PieSlice: Identifiable, Equatable, Sendable {
        public let id: String
        public let label: String
        public let value: Double
    }

    public struct ClassBox: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let members: [String]

        public init(id: String, name: String, members: [String]) {
            self.id = id
            self.name = name
            self.members = members
        }
    }

    public struct ClassRelation: Identifiable, Equatable, Sendable {
        public let id: String
        public let from: String
        public let to: String
        public let kind: String
        public let label: String?

        public init(id: String, from: String, to: String, kind: String, label: String? = nil) {
            self.id = id
            self.from = from
            self.to = to
            self.kind = kind
            self.label = label
        }
    }

    public struct EREntity: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let attributes: [String]

        public init(id: String, name: String, attributes: [String]) {
            self.id = id
            self.name = name
            self.attributes = attributes
        }
    }

    public struct ERRelation: Identifiable, Equatable, Sendable {
        public let id: String
        public let from: String
        public let to: String
        public let cardinality: String
        public let label: String

        public init(id: String, from: String, to: String, cardinality: String, label: String) {
            self.id = id
            self.from = from
            self.to = to
            self.cardinality = cardinality
            self.label = label
        }
    }

    public struct GanttTask: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let status: String
        public let timing: String

        public init(id: String, title: String, status: String, timing: String) {
            self.id = id
            self.title = title
            self.status = status
            self.timing = timing
        }
    }

    public struct GanttSection: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let tasks: [GanttTask]

        public init(id: String, name: String, tasks: [GanttTask]) {
            self.id = id
            self.name = name
            self.tasks = tasks
        }
    }

    public struct MindmapNode: Identifiable, Equatable, Sendable {
        public let id: String
        public let label: String
        public let depth: Int
        public let children: [MindmapNode]

        public init(id: String, label: String, depth: Int, children: [MindmapNode] = []) {
            self.id = id
            self.label = label
            self.depth = depth
            self.children = children
        }
    }

    case flowchart(direction: Direction, nodes: [FlowNode], edges: [FlowEdge])
    case sequence(actors: [String], messages: [SequenceMessage])
    case pie(title: String, slices: [PieSlice])
    case stateDiagram(nodes: [FlowNode], edges: [FlowEdge])
    case classDiagram(classes: [ClassBox], relations: [ClassRelation])
    case erDiagram(entities: [EREntity], relations: [ERRelation])
    case gantt(title: String, sections: [GanttSection])
    case mindmap(root: MindmapNode)
    case unsupported(kind: String)
}

public enum WuMindMermaidParser {
    public static func parse(_ source: String) -> WuMindMermaidDiagram {
        let rawLines = source.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("%%") }
        let lines = rawLines.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let header = lines.first else {
            return .unsupported(kind: "empty")
        }
        let lower = header.lowercased()
        if lower.hasPrefix("flowchart") || lower.hasPrefix("graph") {
            let dir: WuMindMermaidDiagram.Direction = (lower.contains(" lr") || lower.contains(" rl")) ? .leftRight : .topDown
            return parseFlowchart(lines: Array(lines.dropFirst()), direction: dir)
        }
        if lower.hasPrefix("sequencediagram") {
            return parseSequence(lines: Array(lines.dropFirst()))
        }
        if lower.hasPrefix("pie") {
            return parsePie(header: header, lines: Array(lines.dropFirst()))
        }
        if lower.hasPrefix("statediagram") {
            return parseStateDiagram(lines: Array(lines.dropFirst()))
        }
        if lower.hasPrefix("classdiagram") {
            return parseClassDiagram(lines: Array(lines.dropFirst()))
        }
        if lower.hasPrefix("erdiagram") {
            return parseERDiagram(lines: Array(lines.dropFirst()))
        }
        if lower.hasPrefix("gantt") {
            return parseGantt(lines: Array(lines.dropFirst()))
        }
        if lower.hasPrefix("mindmap") {
            return parseMindmap(rawLines: Array(rawLines.dropFirst()))
        }
        return .unsupported(kind: String(header.prefix(32)))
    }

    private static func parseFlowchart(lines: [String], direction: WuMindMermaidDiagram.Direction) -> WuMindMermaidDiagram {
        var nodeOrder: [String] = []
        var nodeLabels: [String: (String, WuMindMermaidDiagram.NodeShape)] = [:]
        var edges: [WuMindMermaidDiagram.FlowEdge] = []

        func registerNode(_ rawToken: String) -> String? {
            let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { return nil }
            let (id, label, shape) = parseNodeToken(token)
            guard !id.isEmpty else { return nil }
            if !nodeOrder.contains(id) { nodeOrder.append(id) }
            if nodeLabels[id] == nil || label != id {
                nodeLabels[id] = (label, shape)
            }
            return id
        }

        let arrowTokens = ["-.->", "==>", "-->", "---", "->"]
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "; "))
            let low = line.lowercased()
            if low.hasPrefix("subgraph ") || low == "end" || low.hasPrefix("style ") || low.hasPrefix("classdef ") || low.hasPrefix("class ") {
                continue
            }
            // Find an arrow operator
            var matchedArrow: (range: Range<String.Index>, token: String)? = nil
            for tok in arrowTokens {
                if let r = line.range(of: tok) {
                    if matchedArrow == nil || r.lowerBound < matchedArrow!.range.lowerBound {
                        matchedArrow = (r, tok)
                    }
                }
            }
            if let arrow = matchedArrow {
                let left = String(line[..<arrow.range.lowerBound]).trimmingCharacters(in: .whitespaces)
                var right = String(line[arrow.range.upperBound...]).trimmingCharacters(in: .whitespaces)
                var edgeLabel: String? = nil
                if right.hasPrefix("|"), let secondBar = right.dropFirst().firstIndex(of: "|") {
                    edgeLabel = String(right[right.index(after: right.startIndex)..<secondBar]).trimmingCharacters(in: .whitespaces)
                    right = String(right[right.index(after: secondBar)...]).trimmingCharacters(in: .whitespaces)
                }
                if let fromID = registerNode(left), let toID = registerNode(right) {
                    edges.append(.init(from: fromID, to: toID, label: edgeLabel, dashed: arrow.token.contains(".")))
                }
            } else {
                _ = registerNode(line)
            }
        }

        // Assign topological layers via BFS from roots for clean layout
        var inDegree: [String: Int] = Dictionary(uniqueKeysWithValues: nodeOrder.map { ($0, 0) })
        var adj: [String: [String]] = [:]
        for e in edges {
            inDegree[e.to, default: 0] += 1
            adj[e.from, default: []].append(e.to)
        }
        var layers: [String: Int] = [:]
        var queue = nodeOrder.filter { (inDegree[$0] ?? 0) == 0 }
        if queue.isEmpty, let first = nodeOrder.first { queue = [first] }
        for q in queue { layers[q] = 0 }
        var head = 0
        while head < queue.count {
            let cur = queue[head]; head += 1
            let curLayer = layers[cur] ?? 0
            for nxt in adj[cur] ?? [] {
                let candidate = min(12, curLayer + 1)
                if candidate > (layers[nxt] ?? -1) {
                    layers[nxt] = candidate
                    if queue.count < 80 { queue.append(nxt) }
                }
            }
        }

        let nodes: [WuMindMermaidDiagram.FlowNode] = nodeOrder.map { id in
            let info = nodeLabels[id] ?? (id, .rect)
            return .init(id: id, label: info.0, shape: info.1, layer: layers[id] ?? 0)
        }
        guard !nodes.isEmpty else { return .unsupported(kind: "flowchart") }
        return .flowchart(direction: direction, nodes: nodes, edges: edges)
    }

    private static func parseNodeToken(_ token: String) -> (String, String, WuMindMermaidDiagram.NodeShape) {
        let patterns: [(open: String, close: String, shape: WuMindMermaidDiagram.NodeShape)] = [
            ("((", "))", .circle),
            ("([", "])", .rounded),
            ("{", "}", .diamond),
            ("[", "]", .rect),
            ("(", ")", .rounded),
        ]
        for p in patterns {
            if let openRange = token.range(of: p.open),
               token.hasSuffix(p.close),
               openRange.upperBound <= token.index(token.endIndex, offsetBy: -p.close.count) {
                let id = String(token[..<openRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                let endIdx = token.index(token.endIndex, offsetBy: -p.close.count)
                let rawLabel = String(token[openRange.upperBound..<endIdx])
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                let cleanID = id.isEmpty ? rawLabel : id
                return (cleanID, rawLabel.isEmpty ? cleanID : rawLabel, p.shape)
            }
        }
        return (token, token, .rect)
    }

    private static func parseSequence(lines: [String]) -> WuMindMermaidDiagram {
        var actors: [String] = []
        var messages: [WuMindMermaidDiagram.SequenceMessage] = []
        func addActor(_ name: String) {
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty && !actors.contains(clean) { actors.append(clean) }
        }
        let arrows = ["-->>", "->>", "-->", "->"]
        for line in lines {
            if line.lowercased().hasPrefix("participant ") || line.lowercased().hasPrefix("actor ") {
                let rest = line.split(separator: " ", maxSplits: 1).last.map(String.init) ?? ""
                let name = rest.components(separatedBy: " as ").first ?? rest
                addActor(name)
                continue
            }
            for arrow in arrows {
                if let r = line.range(of: arrow) {
                    let from = String(line[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                    let after = String(line[r.upperBound...])
                    let parts = after.split(separator: ":", maxSplits: 1)
                    let to = String(parts[0]).trimmingCharacters(in: CharacterSet(charactersIn: "+- "))
                    let label = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
                    if !from.isEmpty && !to.isEmpty {
                        addActor(from); addActor(to)
                        messages.append(.init(id: messages.count, from: from, to: to, label: label, dashed: arrow.hasPrefix("--")))
                    }
                    break
                }
            }
        }
        guard !actors.isEmpty else { return .unsupported(kind: "sequenceDiagram") }
        return .sequence(actors: actors, messages: messages)
    }

    private static func parsePie(header: String, lines: [String]) -> WuMindMermaidDiagram {
        var title = ""
        if let tRange = header.range(of: "title ", options: .caseInsensitive) {
            title = String(header[tRange.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        var slices: [WuMindMermaidDiagram.PieSlice] = []
        for line in lines {
            if line.lowercased().hasPrefix("title ") {
                title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                continue
            }
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let label = String(parts[0]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            let valStr = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if !label.isEmpty, let val = Double(valStr), val > 0 {
                slices.append(.init(id: "\(slices.count)-\(label)", label: label, value: val))
            }
        }
        guard !slices.isEmpty else { return .unsupported(kind: "pie") }
        return .pie(title: title.isEmpty ? "占比分布" : title, slices: slices)
    }

    private static func parseStateDiagram(lines: [String]) -> WuMindMermaidDiagram {
        var nodeOrder: [String] = []
        var nodeLabels: [String: (String, WuMindMermaidDiagram.NodeShape)] = [:]
        var edges: [WuMindMermaidDiagram.FlowEdge] = []

        func register(_ id: String, label: String? = nil, shape: WuMindMermaidDiagram.NodeShape = .rounded) {
            let clean = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            if !nodeOrder.contains(clean) { nodeOrder.append(clean) }
            if let label, !label.isEmpty {
                nodeLabels[clean] = (label, shape)
            } else if nodeLabels[clean] == nil {
                nodeLabels[clean] = (clean, shape)
            }
        }

        for line in lines {
            let low = line.lowercased()
            if low.hasPrefix("direction ") || low.hasPrefix("note ") || low == "{" || low == "}" || low.hasPrefix("classdef ") || low.hasPrefix("class ") {
                continue
            }
            if low.hasPrefix("state "), let asRange = line.range(of: " as ", options: .caseInsensitive) {
                let rawLabel = String(line[line.index(line.startIndex, offsetBy: 6)..<asRange.lowerBound])
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                let id = String(line[asRange.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "{ "))
                register(id, label: rawLabel.isEmpty ? id : rawLabel, shape: .rounded)
                continue
            }
            let arrow = line.contains("-->") ? "-->" : (line.contains("->") ? "->" : nil)
            if let arrow, let range = line.range(of: arrow) {
                var from = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let after = String(line[range.upperBound...])
                let parts = after.split(separator: ":", maxSplits: 1)
                var to = String(parts[0]).trimmingCharacters(in: .whitespaces)
                let edgeLabel = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : nil
                if from == "[*]" {
                    from = "__start__"
                    register(from, label: "● 开始", shape: .circle)
                } else {
                    register(from, shape: .rounded)
                }
                if to == "[*]" {
                    to = "__end__"
                    register(to, label: "◉ 结束", shape: .circle)
                } else {
                    register(to, shape: .rounded)
                }
                edges.append(.init(from: from, to: to, label: edgeLabel, dashed: false))
            }
        }

        // BFS topological layering
        var inDegree: [String: Int] = Dictionary(uniqueKeysWithValues: nodeOrder.map { ($0, 0) })
        var adj: [String: [String]] = [:]
        for e in edges {
            inDegree[e.to, default: 0] += 1
            adj[e.from, default: []].append(e.to)
        }
        var layers: [String: Int] = [:]
        var queue = nodeOrder.filter { (inDegree[$0] ?? 0) == 0 }
        if queue.isEmpty, let first = nodeOrder.first { queue = [first] }
        for q in queue { layers[q] = 0 }
        var head = 0
        while head < queue.count {
            let cur = queue[head]; head += 1
            let curLayer = layers[cur] ?? 0
            for nxt in adj[cur] ?? [] {
                let candidate = min(12, curLayer + 1)
                if candidate > (layers[nxt] ?? -1) {
                    layers[nxt] = candidate
                    if queue.count < 80 { queue.append(nxt) }
                }
            }
        }

        let nodes = nodeOrder.map { id -> WuMindMermaidDiagram.FlowNode in
            let info = nodeLabels[id] ?? (id, .rounded)
            return .init(id: id, label: info.0, shape: info.1, layer: layers[id] ?? 0)
        }
        guard !nodes.isEmpty else { return .unsupported(kind: "stateDiagram") }
        return .stateDiagram(nodes: nodes, edges: edges)
    }

    private static func parseClassDiagram(lines: [String]) -> WuMindMermaidDiagram {
        var classOrder: [String] = []
        var classMembers: [String: [String]] = [:]
        var relations: [WuMindMermaidDiagram.ClassRelation] = []
        var currentClass: String? = nil

        func ensureClass(_ name: String) {
            let clean = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"' `{"))
            guard !clean.isEmpty else { return }
            if !classOrder.contains(clean) { classOrder.append(clean) }
            if classMembers[clean] == nil { classMembers[clean] = [] }
        }

        let relTokens = ["<|--", "--|>", "<|..", "..|>", "*--", "--*", "o--", "--o", "-->", "<--", "..>", "<..", "--", ".."]
        for line in lines {
            if let openClass = currentClass {
                if line == "}" {
                    currentClass = nil
                } else if !line.isEmpty {
                    classMembers[openClass, default: []].append(line)
                }
                continue
            }
            let low = line.lowercased()
            if low.hasPrefix("class ") {
                let rest = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                if let braceIdx = rest.firstIndex(of: "{") {
                    let name = String(rest[..<braceIdx]).trimmingCharacters(in: .whitespaces)
                    ensureClass(name)
                    let trailing = String(rest[rest.index(after: braceIdx)...]).trimmingCharacters(in: .whitespaces)
                    if trailing.hasSuffix("}") {
                        let inner = String(trailing.dropLast()).trimmingCharacters(in: .whitespaces)
                        if !inner.isEmpty { classMembers[name, default: []].append(inner) }
                    } else {
                        currentClass = name
                    }
                } else {
                    ensureClass(rest)
                }
                continue
            }
            var matchedRel: (range: Range<String.Index>, tok: String)? = nil
            for tok in relTokens {
                if let r = line.range(of: tok) {
                    matchedRel = (r, tok)
                    break
                }
            }
            if let rel = matchedRel {
                let from = String(line[..<rel.range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let after = String(line[rel.range.upperBound...])
                let parts = after.split(separator: ":", maxSplits: 1)
                let to = String(parts[0]).trimmingCharacters(in: .whitespaces)
                let label = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : nil
                if !from.isEmpty && !to.isEmpty {
                    ensureClass(from)
                    ensureClass(to)
                    relations.append(.init(id: "\(relations.count)-\(from)-\(to)", from: from, to: to, kind: rel.tok, label: label))
                }
                continue
            }
            if let colon = line.firstIndex(of: ":") {
                let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
                let member = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty && !member.isEmpty && !name.contains(" ") {
                    ensureClass(name)
                    classMembers[name, default: []].append(member)
                }
            }
        }

        let boxes = classOrder.map { name in
            WuMindMermaidDiagram.ClassBox(id: name, name: name, members: classMembers[name] ?? [])
        }
        guard !boxes.isEmpty else { return .unsupported(kind: "classDiagram") }
        return .classDiagram(classes: boxes, relations: relations)
    }

    private static func parseERDiagram(lines: [String]) -> WuMindMermaidDiagram {
        var entityOrder: [String] = []
        var entityAttrs: [String: [String]] = [:]
        var relations: [WuMindMermaidDiagram.ERRelation] = []
        var currentEntity: String? = nil

        func ensureEntity(_ name: String) {
            let clean = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"' `{"))
            guard !clean.isEmpty else { return }
            if !entityOrder.contains(clean) { entityOrder.append(clean) }
            if entityAttrs[clean] == nil { entityAttrs[clean] = [] }
        }

        let relRegex = try? NSRegularExpression(pattern: #"^([A-Za-z0-9_\-]+)\s+([\|\}o\{]{1,2}\-\-[\|\}o\{]{1,2})\s+([A-Za-z0-9_\-]+)\s*:\s*(.+)$"#)
        for line in lines {
            if let open = currentEntity {
                if line == "}" {
                    currentEntity = nil
                } else if !line.isEmpty {
                    entityAttrs[open, default: []].append(line)
                }
                continue
            }
            if let relRegex,
               let match = relRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let rFrom = Range(match.range(at: 1), in: line),
               let rCard = Range(match.range(at: 2), in: line),
               let rTo = Range(match.range(at: 3), in: line),
               let rLabel = Range(match.range(at: 4), in: line) {
                let from = String(line[rFrom])
                let card = String(line[rCard])
                let to = String(line[rTo])
                let label = String(line[rLabel]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                ensureEntity(from)
                ensureEntity(to)
                relations.append(.init(id: "\(relations.count)-\(from)-\(to)", from: from, to: to, cardinality: card, label: label))
                continue
            }
            if let braceIdx = line.firstIndex(of: "{") {
                let name = String(line[..<braceIdx]).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty && !name.contains(" ") {
                    ensureEntity(name)
                    if !line.hasSuffix("}") {
                        currentEntity = name
                    }
                }
            }
        }

        let entities = entityOrder.map { name in
            WuMindMermaidDiagram.EREntity(id: name, name: name, attributes: entityAttrs[name] ?? [])
        }
        guard !entities.isEmpty else { return .unsupported(kind: "erDiagram") }
        return .erDiagram(entities: entities, relations: relations)
    }

    private static func parseGantt(lines: [String]) -> WuMindMermaidDiagram {
        var title = "项目排期"
        var sections: [WuMindMermaidDiagram.GanttSection] = []
        var currentName = "主计划"
        var currentTasks: [WuMindMermaidDiagram.GanttTask] = []

        func flushSection() {
            if !currentTasks.isEmpty {
                sections.append(.init(id: "\(sections.count)-\(currentName)", name: currentName, tasks: currentTasks))
                currentTasks = []
            }
        }

        for line in lines {
            let low = line.lowercased()
            if low.hasPrefix("title ") {
                title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if low.hasPrefix("dateformat ") || low.hasPrefix("axisformat ") || low.hasPrefix("excludes ") || low.hasPrefix("todaymarker ") {
                continue
            }
            if low.hasPrefix("section ") {
                flushSection()
                currentName = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                continue
            }
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let taskTitle = String(parts[0]).trimmingCharacters(in: .whitespaces)
            let tokens = String(parts[1]).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard !taskTitle.isEmpty else { continue }
            var status = "normal"
            var detailTokens: [String] = []
            for tok in tokens {
                let tLow = tok.lowercased()
                if ["done", "active", "crit", "milestone"].contains(tLow) {
                    status = tLow
                } else {
                    detailTokens.append(tok)
                }
            }
            let timing = detailTokens.joined(separator: " · ")
            currentTasks.append(.init(id: "\(sections.count)-\(currentTasks.count)-\(taskTitle)", title: taskTitle, status: status, timing: timing))
        }
        flushSection()
        guard !sections.isEmpty else { return .unsupported(kind: "gantt") }
        return .gantt(title: title, sections: sections)
    }

    private static func parseMindmap(rawLines: [String]) -> WuMindMermaidDiagram {
        struct FlatNode {
            let indent: Int
            let label: String
        }
        var items: [FlatNode] = []
        for raw in rawLines {
            let expanded = raw.replacingOccurrences(of: "\t", with: "    ")
            let indent = expanded.prefix(while: { $0 == " " }).count
            var label = expanded.trimmingCharacters(in: .whitespaces)
            // Strip common Mermaid mindmap shape delimiters
            let wrappers: [(String, String)] = [("((", "))"), ("{{", "}}"), ("([", "])"), ("[", "]"), ("(", ")"), (")", "(")]
            for (open, close) in wrappers where label.hasPrefix(open) && label.hasSuffix(close) && label.count > open.count + close.count {
                label = String(label.dropFirst(open.count).dropLast(close.count)).trimmingCharacters(in: .whitespaces)
                break
            }
            // Skip `root((...))` prefix word if left over
            if label.lowercased().hasPrefix("root") {
                let after = String(label.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                for (open, close) in wrappers where after.hasPrefix(open) && after.hasSuffix(close) && after.count > open.count + close.count {
                    label = String(after.dropFirst(open.count).dropLast(close.count)).trimmingCharacters(in: .whitespaces)
                    break
                }
            }
            guard !label.isEmpty else { continue }
            items.append(FlatNode(indent: indent, label: label))
        }
        guard !items.isEmpty else { return .unsupported(kind: "mindmap") }

        var cursor = 0
        func buildNode(depth: Int) -> WuMindMermaidDiagram.MindmapNode {
            let idx = cursor
            let current = items[idx]
            cursor += 1
            var children: [WuMindMermaidDiagram.MindmapNode] = []
            while cursor < items.count && items[cursor].indent > current.indent {
                children.append(buildNode(depth: depth + 1))
            }
            return .init(id: "mm-\(idx)-\(current.label)", label: current.label, depth: depth, children: children)
        }

        let root = buildNode(depth: 0)
        if cursor < items.count {
            var extra = root.children
            while cursor < items.count {
                extra.append(buildNode(depth: 1))
            }
            return .mindmap(root: .init(id: root.id, label: root.label, depth: 0, children: extra))
        }
        return .mindmap(root: root)
    }
}
