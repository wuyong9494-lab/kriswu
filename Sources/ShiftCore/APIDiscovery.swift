import Foundation

/// 网页向服务器取数据的一次请求（App 在内置浏览器里记录下来，只保存在手机内存中）。
public struct CapturedRequest: Codable, Hashable, Sendable {
    public var url: String
    public var method: String
    public var headers: [String: String]
    public var requestBody: String?
    public var status: Int
    public var body: String

    public init(url: String, method: String, headers: [String: String] = [:], requestBody: String? = nil,
                status: Int = 200, body: String = "") {
        self.url = url
        self.method = method
        self.headers = headers
        self.requestBody = requestBody
        self.status = status
        self.body = body
    }

    enum CodingKeys: String, CodingKey {
        case url, method, headers, status, body
        case requestBody = "reqBody"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        method = (try? c.decode(String.self, forKey: .method)) ?? "GET"
        headers = (try? c.decode([String: String].self, forKey: .headers)) ?? [:]
        requestBody = try? c.decode(String.self, forKey: .requestBody)
        status = (try? c.decode(Int.self, forKey: .status)) ?? 0
        body = (try? c.decode(String.self, forKey: .body)) ?? ""
    }

    /// 接口的「身份」：请求方法 + 不带参数的地址，例如 "GET http://host/api/duty/my"。
    public var signature: String {
        let base = url.split(separator: "?", maxSplits: 1).first.map(String.init) ?? url
        return "\(method.uppercased()) \(base)"
    }

    /// 把地址参数和请求内容里的日期都往后推几天，用来取下一周的数据。
    public func shifted(days: Int) -> CapturedRequest {
        var copy = self
        copy.url = DateShifter.shift(url, days: days)
        copy.requestBody = requestBody.map { DateShifter.shift($0, days: days) }
        copy.body = ""
        return copy
    }

    private static let datePatterns = [
        try! NSRegularExpression(pattern: #"(?<!\d)(20\d{2})[-/](\d{1,2})[-/](\d{1,2})(?!\d)"#),
        try! NSRegularExpression(pattern: #"(?<!\d)(20\d{2})(\d{2})(\d{2})(?!\d)"#),
    ]

    /// 请求参数里的日期范围，例如 start=2026-10-05&end=2026-10-11 → 10/5…10/11。
    /// 没有日期、或者只有一个日期时返回那一天。
    public var dateWindow: ClosedRange<DayKey>? {
        let text = (url.removingPercentEncoding ?? url) + " " + (requestBody ?? "")
        let ns = text as NSString
        let matches = Self.datePatterns.flatMap { $0.matches(in: text, range: NSRange(location: 0, length: ns.length)) }
        let days = matches.compactMap { m -> DayKey? in
            guard let y = Int(ns.substring(with: m.range(at: 1))), let mo = Int(ns.substring(with: m.range(at: 2))),
                  let d = Int(ns.substring(with: m.range(at: 3))), DayKey.isValid(year: y, month: mo, day: d) else { return nil }
            return DayKey(year: y, month: mo, day: d)
        }
        // 超过两个不同的日期（比如还有个版本号 v=20261001）：看不出哪个是范围，不用
        guard Set(days).count <= 2, let lo = days.min(), let hi = days.max() else { return nil }
        return lo...hi
    }

    /// 请求里有没有日期参数（没有的话往后推也取不到别的周）。
    public var hasDateParameter: Bool {
        DateShifter.shift(url, days: 7) != url || requestBody.map { DateShifter.shift($0, days: 7) != $0 } ?? false
    }
}

/// 在一段文字（网址、请求内容）里找日期并整体平移，保持原来的写法。
/// 支持 2026-10-05、2026/10/05、20261005，以及 10 位秒 / 13 位毫秒时间戳。
public enum DateShifter {
    private static let patterns: [(NSRegularExpression, Kind)] = [
        (try! NSRegularExpression(pattern: #"(?<!\d)(20\d{2})(-|/|%2[Ff])(\d{1,2})\2(\d{1,2})(?!\d)"#), .separated),
        (try! NSRegularExpression(pattern: #"(?<!\d)(20\d{2})(\d{2})(\d{2})(?!\d)"#), .compact),
        (try! NSRegularExpression(pattern: #"(?<!\d)(1[5-9]\d{11})(?!\d)"#), .millis),
        (try! NSRegularExpression(pattern: #"(?<!\d)(1[5-9]\d{8})(?!\d)"#), .seconds),
    ]
    private static let cacheBusterPrefix = try! NSRegularExpression(
        pattern: #"(?:[?&]|["'])(?:_|_t|t|ts|timestamp|nocache|cb|v|nonce|reqTime|requestTime)(?:=|["']\s*:\s*["']?)$"#,
        options: .caseInsensitive)

    private enum Kind { case separated, compact, millis, seconds }

    public static func shift(_ text: String, days: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var s = text
        for (re, kind) in patterns {
            let ns = s as NSString
            var out = ""
            var last = 0
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let whole = ns.substring(with: m.range)
                if (kind == .millis || kind == .seconds), isCacheBuster(before: m.range.location, in: ns) {
                    out += whole
                } else {
                    out += replacement(for: m, in: ns, kind: kind, days: days, calendar: calendar) ?? whole
                }
                last = m.range.location + m.range.length
            }
            s = out + ns.substring(from: last)
        }
        return s
    }

    private static func isCacheBuster(before location: Int, in ns: NSString) -> Bool {
        let start = max(0, location - 24)
        let prefix = ns.substring(with: NSRange(location: start, length: location - start))
        return cacheBusterPrefix.firstMatch(in: prefix, range: NSRange(prefix.startIndex..., in: prefix)) != nil
    }

    private static func replacement(for m: NSTextCheckingResult, in ns: NSString, kind: Kind, days: Int,
                                     calendar: Calendar) -> String? {
        func group(_ i: Int) -> String { ns.substring(with: m.range(at: i)) }
        switch kind {
        case .separated, .compact:
            let (y, mo, d) = kind == .separated
                ? (Int(group(1)), Int(group(3)), Int(group(4)))
                : (Int(group(1)), Int(group(2)), Int(group(3)))
            guard let y, let mo, let d, DayKey.isValid(year: y, month: mo, day: d) else { return nil }
            let key = DayKey(year: y, month: mo, day: d).adding(days: days, calendar: calendar)
            if kind == .compact { return String(format: "%04d%02d%02d", key.year, key.month, key.day) }
            let sep = group(2)
            // 保持原来是否补零的写法
            let pad = group(3).count == 2 || group(4).count == 2
            let mm = pad ? String(format: "%02d", key.month) : String(key.month)
            let dd = pad ? String(format: "%02d", key.day) : String(key.day)
            return "\(key.year)\(sep)\(mm)\(sep)\(dd)"
        case .millis:
            guard let v = Int64(group(1)) else { return nil }
            return String(v + Int64(days) * 86_400_000)
        case .seconds:
            guard let v = Int64(group(1)) else { return nil }
            return String(v + Int64(days) * 86_400)
        }
    }
}

/// HTTP 200 也可能是会话过期。只在业务外层检查状态，保留排班行本身的 status / code 字段。
public enum ScheduleReplyPolicy {
    private static func scalar(_ value: Any) -> String {
        String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func isSuccessful(_ json: Any) -> Bool {
        if let array = json as? [Any] { return !array.isEmpty }
        guard let dict = json as? [String: Any], !dict.isEmpty else { return false }
        for key in ["ok", "success"] {
            if let value = dict[key], !["1", "true"].contains(scalar(value)) { return false }
        }
        for key in ["code", "status"] {
            if let value = dict[key], !["0", "200", "ok", "success"].contains(scalar(value)) { return false }
        }
        if let error = dict["error"], !(error is NSNull),
           !["", "0", "false"].contains(scalar(error)) { return false }
        for key in ["message", "msg"] {
            if let value = dict[key] as? String {
                let text = scalar(value)
                if ["未登录", "登录过期", "重新登录", "auth_expired", "unauthorized", "login required"].contains(where: text.contains) { return false }
            }
        }
        if dict["data"] is NSNull { return false }
        for key in ["data", "result"] {
            if let nested = dict[key] as? [String: Any], !nested.isEmpty,
               (nested["data"] != nil || nested["list"] != nil || nested["rows"] != nil),
               !isSuccessful(nested) { return false }
        }
        return true
    }

    /// 请求跨度不能充当响应覆盖证明。只合并明确返回的日期（包括明确的“无分工”）。
    public static func entries(_ body: String, request: CapturedRequest, aliases: [String],
                               matcher: ShiftMatcher, reference: DayKey) -> [DayKey: String] {
        let result = JSONScheduleExtractor.extract(body, aliases: aliases, matcher: matcher,
                                                   reference: reference, requireNamedMatch: true)
        if let window = request.dateWindow, window.lowerBound != window.upperBound,
           !result.keys.allSatisfy(window.contains) { return [:] }
        return result
    }
}

/// 从接口返回的 JSON 里认出「日期 → 分工」。不依赖字段名：
/// 哪个字段的值大多是日期就当日期；哪个字段的值最像班次（组A、白班、无分工…）就当分工；
/// 如果是多人数据，用名字过滤出自己的那几条。
public enum JSONScheduleExtractor {
    public static func extract(_ text: String, aliases: [String], matcher: ShiftMatcher,
                               reference: DayKey, requireNamedMatch: Bool = false) -> [DayKey: String] {
        guard let first = text.trimmingCharacters(in: .whitespacesAndNewlines).first, first == "{" || first == "[",
              let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)),
              ScheduleReplyPolicy.isSuccessful(json) else { return [:] }
        let parser = ScheduleParser(aliases: aliases, reference: reference)
        let dates = DateTokenParser(reference: reference)
        var best: [DayKey: String] = [:]
        for table in tables(in: json) {
            if requireNamedMatch, !parser.aliases.isEmpty {
                let names = table.flatMap { row in
                    row.compactMap { key, value -> String? in
                        guard ["username", "realname", "employeename", "姓名"].contains(key.lowercased()),
                              !value.isEmpty else { return nil }
                        return value
                    }
                }
                if !names.isEmpty && !names.contains(where: parser.isMe) { continue }
            }
            let entries = extract(table, parser: parser, dates: dates, matcher: matcher)
            if entries.count > best.count
                || (entries.count == best.count && !entries.isEmpty && entries.sorted { $0.key < $1.key }.description
                    < best.sorted { $0.key < $1.key }.description) { best = entries }
        }
        return best
    }

    /// JSON 里所有「对象数组」（每个对象拍平成 字段路径 → 文字）。按键名排序遍历保证结果确定性。
    static func tables(in json: Any) -> [[[String: String]]] {
        var result: [[[String: String]]] = []
        func visit(_ value: Any) {
            if let array = value as? [Any] {
                let objects = array.compactMap { $0 as? [String: Any] }
                if !objects.isEmpty { result.append(objects.map { flatten($0) }) }
                array.forEach(visit)
            } else if let dict = value as? [String: Any] {
                for key in dict.keys.sorted() {
                    if let v = dict[key] { visit(v) }
                }
            }
        }
        visit(json)
        return result
    }

    /// {"date":"…","duty":{"group":"组A"},"tags":["组A","组E"]} → ["date": "…", "duty.group": "组A", "tags": "组A、组E"]
    static func flatten(_ dict: [String: Any], prefix: String = "") -> [String: String] {
        var out: [String: String] = [:]
        for k in dict.keys.sorted() {
            guard let v = dict[k] else { continue }
            let key = prefix.isEmpty ? k : "\(prefix).\(k)"
            if let d = v as? [String: Any] {
                out.merge(flatten(d, prefix: key)) { a, _ in a }
            } else if let a = v as? [Any] {
                let scalars = a.compactMap(scalar)
                if !scalars.isEmpty { out[key] = scalars.joined(separator: "、") }
                // 对象数组：同一字段的值合并，例如 duties[].group → "组A、组E"
                var merged: [String: [String]] = [:]
                for case let d as [String: Any] in a {
                    for (sk, sv) in flatten(d, prefix: key) { merged[sk, default: []].append(sv) }
                }
                for sk in merged.keys.sorted() {
                    if let values = merged[sk] { out[sk] = values.joined(separator: "、") }
                }
            } else if let s = scalar(v) {
                out[key] = s
            }
        }
        return out
    }

    private static func scalar(_ v: Any) -> String? {
        if v is NSNull { return nil }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    private static let zonedDateTime = try! NSRegularExpression(
        pattern: #"^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?\s*(Z|[+-]\d{2}:?\d{2})$"#)

    /// 「2026-10-04T16:00:00.000+0000」这种带时区的时间：换算成手机所在时区的日期
    /// （Java 后端常按 UTC 输出，北京时间 10 月 5 日 0 点会写成 10 月 4 日 16 点）
    /// 值班网站在北京时间：带时区的时间、时间戳都按北京时间换算成日期（人在外地时区也不会错一天）
    static let siteCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }()

    static func zonedDay(_ value: String) -> DayKey? {
        let s = value.trimmingCharacters(in: .whitespaces)
        let ns = s as NSString
        guard let m = zonedDateTime.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func int(_ i: Int) -> Int? { m.range(at: i).location == NSNotFound ? nil : Int(ns.substring(with: m.range(at: i))) }
        guard let y = int(1), let mo = int(2), let d = int(3), let h = int(4), let mi = int(5) else { return nil }
        let zone = ns.substring(with: m.range(at: 7))
        var offset = 0
        if zone != "Z" {
            let digits = zone.dropFirst().replacingOccurrences(of: ":", with: "")
            guard let hh = Int(digits.prefix(2)), let mm = Int(digits.suffix(2)) else { return nil }
            offset = (hh * 3600 + mm * 60) * (zone.hasPrefix("-") ? -1 : 1)
        }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let local = utc.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: int(6) ?? 0))
        else { return nil }
        return DayKey(date: local.addingTimeInterval(TimeInterval(-offset)), calendar: siteCalendar)
    }

    static func day(from value: String, dates: DateTokenParser) -> DayKey? {
        if let d = zonedDay(value) { return d }
        if let d = dates.parse(value) { return d }
        // 毫秒 / 秒时间戳
        if value.count == 13 || value.count == 10, let n = Double(value), n > 1_400_000_000 {
            let date = Date(timeIntervalSince1970: value.count == 13 ? n / 1000 : n)
            return DayKey(date: date, calendar: siteCalendar)
        }
        return nil
    }

    /// 全员排班表里的岗位列：「组A」「assignments.组A」「telemetry」「遥测」「值班交班前」……
    static func isPostColumn(_ key: String, matcher: ShiftMatcher) -> Bool {
        let last = String(key.split(separator: ".").last ?? Substring(key)).trimmingCharacters(in: .whitespaces)
        return SiteAPI.post(forColumn: key, matcher: matcher) != nil || SiteAPI.columnPosts.values.contains(last)
            || ["值班交班前", "值班交接前"].contains(last)
    }

    private static let shiftKeyHints = ["shift", "duty", "group", "post", "work", "task", "job", "class", "team",
                                        "分工", "班", "组", "岗", "职"]

    /// 日期字段：至少一半的行能解析出日期；有好几个时（如「值班日期」和「更新时间」）取不同日期最多的。
    static func dateKey(in rows: [[String: String]], dates: DateTokenParser) -> String? {
        Set(rows.flatMap(\.keys)).compactMap { k -> (String, Int, Int)? in
            let parsed = rows.compactMap { $0[k].flatMap { day(from: $0, dates: dates) } }
            guard !parsed.isEmpty, parsed.count * 2 >= rows.count else { return nil }
            return (k, Set(parsed).count, parsed.count)
        }
        .max { ($0.1, $0.2, $1.0) < ($1.1, $1.2, $0.0) }?.0
    }

    static func extract(_ rows: [[String: String]], parser: ScheduleParser, dates: DateTokenParser,
                        matcher: ShiftMatcher) -> [DayKey: String] {
        let keys = Set(rows.flatMap(\.keys))

        // 1. 日期字段
        guard let dateKey = dateKey(in: rows, dates: dates) else { return [:] }

        // 2. 多人数据：找出包含自己名字的字段，只保留自己的行
        // 我的名字出现在最多行里的那个字段；一样多时按字段名取，每次都选同一个
        var personKey: String?
        var personRows = 0
        for k in keys.sorted() where k != dateKey && !k.lowercased().contains("flag") {
            let n = rows.filter { row in row[k].map(parser.isMe) ?? false }.count
            if n > personRows { personKey = k; personRows = n }
        }
        // 我的名字出现在「组A」「telemetry」这种岗位列里：这是全员排班表（每个岗位一列、格子里是人名），不是「我的班」。
        // 从这里读会把同一行别的岗位上的同事名字当成我的班（全员排班另有地方读）
        if let personKey, isPostColumn(personKey, matcher: matcher) { return [:] }
        // 没认出我、却有好几个岗位列（组A、组B、遥测……）：也是全员排班表
        if personKey == nil, keys.filter({ isPostColumn($0, matcher: matcher) }).count >= 2 { return [:] }
        let mine: [[String: String]] = personKey.map { k in rows.filter { row in row[k].map(parser.isMe) ?? false } } ?? rows

        // 没认出自己、又是每天好几条的多人数据：认不准，放弃
        if personKey == nil {
            let days = Set(rows.compactMap { $0[dateKey].flatMap { day(from: $0, dates: dates) } })
            if !days.isEmpty && rows.count > days.count * 2 { return [:] }
        }

        // 3. 分工字段：值最像班次的那个字段
        func score(_ k: String) -> Int {
            let values = mine.compactMap { $0[k] }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !values.isEmpty else { return 0 }
            var s = 0
            for v in values {
                if v.allSatisfy({ $0.isNumber || "-:./ ".contains($0) }) { s -= 3; continue }   // 数字、时间、ID
                if day(from: v, dates: dates) != nil { s -= 3; continue }
                if DateTokenParser.cleaned(v).isEmpty { s -= 2; continue }                      // 只有星期
                if v.count > 40 { s -= 1; continue }
                if matcher.match(v) != nil { s += 3 }
                if parser.isMe(v) { s -= 3 }
                // 像人名、又不像班次（「戴明」「韩松」）：多半是交接人、填表人这类字段，不是我的班
                else if matcher.match(v) == nil && RosterExtractor.looksLikeName(v) { s -= 3 }
            }
            let lower = k.lowercased()
            if shiftKeyHints.contains(where: { lower.contains($0) }) { s += values.count }
            if lower.hasSuffix("id") || lower.contains("time") || lower.contains("week") { s -= values.count }
            return s
        }
        // 分数一样时按字段名挑（每次都挑同一个，不会这次读这个字段、下次读那个）
        let excludedKeys: [String] = [dateKey, personKey].compactMap { $0 }
        let scoredKeys: [(String, Int)] = keys.subtracting(excludedKeys).map { ($0, score($0)) }
        let positiveKeys = scoredKeys.filter { $0.1 > 0 }
        let shiftKey = positiveKeys.max {
            $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 > $1.0
        }?.0
        // 全周明确为空的分工字段也有效。缺字段、null、只有日期的行不能据此清空旧班。
        let explicitEmptyKey = ["groupNames", "shiftName", "postName", "分工", "班次"].first { field in
            mine.contains { $0[field]?.trimmingCharacters(in: .whitespacesAndNewlines) == "" }
        }
        guard let shiftKey = shiftKey ?? explicitEmptyKey else { return [:] }

        var entries: [DayKey: String] = [:]
        for row in mine {
            guard let d = row[dateKey].flatMap({ day(from: $0, dates: dates) }) else { continue }
            guard let raw = row[shiftKey]?.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
            // 有这一天的记录、分工却是空的：网页上显示的是「无分工」
            guard !raw.isEmpty else {
                if entries[d] == nil { entries[d] = "无分工" }
                continue
            }
            let value = parser.removingAliases(raw).isEmpty ? raw : parser.removingAliases(raw)
            if let existing = entries[d], existing != "无分工" {
                if !existing.components(separatedBy: "+").contains(value) { entries[d] = existing + "+" + value }
            } else {
                entries[d] = value
            }
        }
        return entries
    }
}

/// 从记录下来的请求里挑出排班接口。
public enum APIDiscovery {
    public struct Found: Sendable {
        public var request: CapturedRequest
        public var entries: [DayKey: String]
    }

    /// 优先用上次认出的接口（signature 相同）；否则在所有返回 JSON 的请求里挑认出天数最多的。
    public static func find(in captured: [CapturedRequest], preferred: String?, aliases: [String],
                            matcher: ShiftMatcher, reference: DayKey) -> Found? {
        let ok = captured.filter { (200..<300).contains($0.status) }
        func best(_ candidates: [CapturedRequest]) -> Found? {
            var best: Found?
            for request in candidates {
                let entries = ScheduleReplyPolicy.entries(request.body, request: request, aliases: aliases, matcher: matcher, reference: reference)
                if entries.count > (best?.entries.count ?? 0) { best = Found(request: request, entries: entries) }
            }
            return best
        }
        // 上次认出的接口这次读不出我的班（网站改了、或者上次认错了）：在所有请求里重新找
        if let sig = preferred, let found = best(ok.filter { $0.signature == sig }) { return found }
        return best(ok)
    }
}
