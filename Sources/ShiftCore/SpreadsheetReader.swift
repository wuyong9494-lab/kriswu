import Foundation
#if canImport(Compression)
import Compression
#endif
#if canImport(FoundationXML)
import FoundationXML   // Linux 上 XMLParser 在这里
#endif

/// 通用表格文本 / HTML 表格解析器（供数传计划导入、剪贴板表格读取与文档解析共用）
public enum TabularTextParser {
    /// 制表符（从表格里复制出来的）或逗号（CSV）分隔的文字。一格里有换行、分隔符时整格带引号，引号写成两个
    public static func rows(_ text: String, separator: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var atFieldStart = true
        var chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else {
                    field.append(c)
                }
            } else if c == "\"" && atFieldStart {
                quoted = true
                atFieldStart = false
            } else if c == separator {
                row.append(field); field = ""; atFieldStart = true
            } else if c == "\n" {
                row.append(field); rows.append(row); row = []; field = ""; atFieldStart = true
            } else {
                field.append(c)
                atFieldStart = false
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    /// 复制出来的网页表格（剪贴板里的 HTML）：一格里的换行保得住。
    /// 合并单元格（rowspan / colspan）盖住的位置补成空格子，和复制出来的文字一样由上面那格往下带
    public static func htmlRows(_ html: String) -> [[String]] {
        func regex(_ pattern: String) -> NSRegularExpression {
            try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
        }
        let rowPattern = regex(#"<tr\b[^>]*>(.*?)</tr\s*>"#)
        let cellPattern = regex(#"<t([dh])\b([^>]*)>(.*?)</t\1\s*>"#)
        let ns = html as NSString
        var rows: [[String]] = []
        var covered: [Int: Int] = [:]   // 列 → 上面合并下来、还要盖住几行
        for tr in rowPattern.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let inner = ns.substring(with: tr.range(at: 1))
            let innerNS = inner as NSString
            var row: [String] = []
            var next: [Int: Int] = [:]
            func skipCovered() {
                while let n = covered[row.count], n > 0 {
                    if n > 1 { next[row.count] = n - 1 }
                    row.append("")
                }
            }
            for td in cellPattern.matches(in: inner, range: NSRange(location: 0, length: innerNS.length)) {
                skipCovered()
                let attributes = innerNS.substring(with: td.range(at: 2))
                let rowspan = max(1, span("rowspan", in: attributes))
                let colspan = max(1, span("colspan", in: attributes))
                let column = row.count
                row.append(cellText(innerNS.substring(with: td.range(at: 3))))
                row.append(contentsOf: Array(repeating: "", count: colspan - 1))
                if rowspan > 1 { for c in column..<(column + colspan) { next[c] = rowspan - 1 } }
            }
            skipCovered()
            covered = next
            if !row.isEmpty { rows.append(row) }
        }
        return rows
    }

    private static func span(_ name: String, in attributes: String) -> Int {
        let pattern = try! NSRegularExpression(pattern: name + #"\s*=\s*["']?(\d+)"#, options: [.caseInsensitive])
        let ns = attributes as NSString
        guard let m = pattern.firstMatch(in: attributes, range: NSRange(location: 0, length: ns.length)) else { return 1 }
        return Int(ns.substring(with: m.range(at: 1))) ?? 1
    }

    /// 一格的 HTML → 文字：<br>、段落换行，去掉标签，转回 &amp; 这类字符
    static func cellText(_ html: String) -> String {
        var s = html.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"</(p|div|li)\s*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[ \t]*\n[ \t\n]*"#, with: "\n", options: .regularExpression)
        let named = ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"]
        for (entity, char) in named { s = s.replacingOccurrences(of: entity, with: char) }
        let numeric = try! NSRegularExpression(pattern: #"&#(x[0-9a-fA-F]+|\d+);"#)
        let ns = s as NSString
        var out = ""
        var at = 0
        for m in numeric.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at))
            let code = ns.substring(with: m.range(at: 1))
            let value = code.hasPrefix("x") || code.hasPrefix("X") ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
            out += value.flatMap { Unicode.Scalar($0) }.map { String(Character($0)) } ?? ns.substring(with: m.range)
            at = m.range.location + m.range.length
        }
        out += ns.substring(from: at)
        return out.replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 读 Excel（.xlsx）文件的各张表：只取每一格的文字（供数传计划与 WuMind 文档解析共用）
public enum XLSXReader {
    /// 第一张表
    public static func rows(_ data: Data) -> [[String]]? {
        sheets(data)?.first
    }

    /// 每一张表，按 sheet1、sheet2… 的顺序
    public static func sheets(_ data: Data) -> [[[String]]]? {
        guard let files = unzip(data, wanted: { $0 == "xl/sharedStrings.xml" || $0.hasPrefix("xl/worksheets/sheet") }) else { return nil }
        let shared = files["xl/sharedStrings.xml"].map(SharedStrings.parse) ?? []
        let names = files.keys.filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
            .sorted { a, b in (Int(a.filter(\.isNumber)) ?? 0) < (Int(b.filter(\.isNumber)) ?? 0) }
        guard !names.isEmpty else { return nil }
        return names.compactMap { files[$0] }.map { Sheet.parse($0, shared: shared) }
    }

    /// 只解压用得到的几个文件
    static func unzip(_ data: Data, wanted: (String) -> Bool) -> [String: Data]? {
        let bytes = [UInt8](data)
        func u16(_ o: Int) -> Int { o + 1 < bytes.count ? Int(bytes[o]) | Int(bytes[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { o + 3 < bytes.count ? u16(o) | u16(o + 2) << 16 : 0 }
        // 文件末尾的目录索引
        guard bytes.count > 22, let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 65_557), by: -1)
            .first(where: { u32($0) == 0x06054b50 }) else { return nil }
        var offset = u32(end + 16)
        let count = u16(end + 10)
        var files: [String: Data] = [:]
        for _ in 0..<count {
            guard u32(offset) == 0x02014b50 else { break }
            let method = u16(offset + 10)
            let compressed = u32(offset + 20), size = u32(offset + 24)
            let nameLength = u16(offset + 28), extra = u16(offset + 30), comment = u16(offset + 32)
            let local = u32(offset + 42)
            let nameEnd = min(bytes.count, offset + 46 + nameLength)
            let name = String(decoding: bytes[min(bytes.count, offset + 46)..<nameEnd], as: UTF8.self)
            offset += 46 + nameLength + extra + comment
            guard wanted(name), u32(local) == 0x04034b50 else { continue }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + compressed <= bytes.count else { continue }
            let raw = Array(bytes[start..<start + compressed])
            if method == 0 {
                files[name] = Data(raw)
            } else if method == 8, let inflated = inflate(raw, size: size) {
                files[name] = inflated
            }
        }
        return files
    }

    static func inflate(_ raw: [UInt8], size: Int) -> Data? {
        #if canImport(Compression)
        guard size > 0, !raw.isEmpty else { return size == 0 ? Data() : nil }
        var out = [UInt8](repeating: 0, count: size)
        let n = raw.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                compression_decode_buffer(dst.baseAddress!, size, src.baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n == size ? Data(out) : nil
        #else
        return nil
        #endif
    }

    /// xl/sharedStrings.xml：每个 <si> 一段文字（可能分成好几段 <r><t>）
    final class SharedStrings: NSObject, XMLParserDelegate {
        var strings: [String] = []
        private var current: String?
        private var inText = false

        static func parse(_ data: Data) -> [String] {
            let d = SharedStrings()
            let parser = XMLParser(data: data)
            parser.delegate = d
            parser.parse()
            return d.strings
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            if name == "si" { current = "" }
            if name == "t" { inText = true }
            // 注音（rPh）里的字不要
            if name == "rPh" { inText = false }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inText { current? += string }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "t" { inText = false }
            if name == "si" { strings.append(current ?? ""); current = nil }
        }
    }

    /// 表格：<row><c r="B2" t="s"><v>3</v></c>…；t="s" 是共享文字的编号，inlineStr 是 <is><t>，别的直接是 <v>
    final class Sheet: NSObject, XMLParserDelegate {
        private let shared: [String]
        private var cells: [Int: [Int: String]] = [:]
        private var ref = "", type = "", value = ""
        private var reading = false
        private var nextRow = 0, nextColumn = 0

        init(shared: [String]) { self.shared = shared }

        static func parse(_ data: Data, shared: [String]) -> [[String]] {
            let s = Sheet(shared: shared)
            let parser = XMLParser(data: data)
            parser.delegate = s
            parser.parse()
            guard let last = s.cells.keys.max() else { return [] }
            return (0...last).map { r in
                let row = s.cells[r] ?? [:]
                guard let width = row.keys.max() else { return [] }
                return (0...width).map { row[$0] ?? "" }
            }
        }

        /// 「B12」→（11, 1）
        static func position(_ ref: String) -> (row: Int, column: Int)? {
            var column = 0, digits = ""
            for ch in ref.uppercased() {
                if let a = ch.asciiValue, a >= 65, a <= 90 { column = column * 26 + Int(a - 64) } else if ch.isNumber { digits.append(ch) }
            }
            guard column > 0, let row = Int(digits) else { return nil }
            return (row - 1, column - 1)
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            switch name {
            case "row":
                if let r = attributes["r"].flatMap(Int.init) { nextRow = r - 1 }
                nextColumn = 0
            case "c":
                ref = attributes["r"] ?? ""
                type = attributes["t"] ?? ""
                value = ""
            case "v", "t":
                reading = true
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if reading { value += string }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "v", "t":
                reading = false
            case "c":
                let pos = Self.position(ref) ?? (row: nextRow, column: nextColumn)
                let text = type == "s" ? Int(value).flatMap { $0 < shared.count ? shared[$0] : nil } ?? "" : value
                if !text.isEmpty { cells[pos.row, default: [:]][pos.column] = text }
                nextColumn = pos.column + 1
            case "row":
                nextRow += 1
            default: break
            }
        }
    }
}
