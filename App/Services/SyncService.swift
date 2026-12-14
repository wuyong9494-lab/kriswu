import Foundation
import BackgroundTasks

enum SyncError: LocalizedError {
    case badURL
    case http(Int)
    case needsLogin
    case undecodable

    var errorDescription: String? {
        switch self {
        case .badURL: return "网址不对：到「设置 › 账号与同步」检查排班页面网址"
        case .http(let code): return "网站暂时打不开（错误 \(code)），过一会儿会自动再试"
        case .needsLogin: return "登录已过期，自动登录没成功：请检查「设置 › 账号与同步」里的账号密码；网站要验证码时，点「在值班网站登录」手动登录一次"
        case .undecodable: return "网站返回的内容认不出来，可能网站改版了，过一会儿会自动再试"
        }
    }
}

enum SyncService {
    struct Outcome {
        var result: ParseResult
        /// 这次用上的数据接口（下次优先用它）；读网页内容时为 nil
        var apiSignature: String?
        /// 全员排班（用于搜索成员）
        var roster: Roster = [:]
        /// 各组的工作内容
        var groupNotes: [String: String] = [:]
        /// 人名后括号里的数字：还有几天待休
        var restBalance: [String: Int] = [:]
        /// 网站数据接口有哪些字段（「接口字段查看」）
        var apiFields: [APIFieldTable] = []
        /// 网站接口里的人员设置、公告、固定遥测日子
        var site = SiteAPI.Result()
    }

    /// 全员排班接口：再取上一周和后面三周，「值班表」里可以前后切换日期。
    private static func rosterRequests(in captured: [CapturedRequest], reference: DayKey,
                                       matcher: ShiftMatcher) -> [CapturedRequest] {
        var best: CapturedRequest?
        var bestCount = 0
        var bestDays = Set<DayKey>()
        var capturedDays = Set<DayKey>()
        var capturedKeys = Set<String>()
        for request in captured where (200..<300).contains(request.status) {
            capturedKeys.insert(requestDedupKey(request))
            let roster = teamRoster(request.body, reference: reference, matcher: matcher)
            let days = Set(roster.values.flatMap(\.keys))
            capturedDays.formUnion(days)
            let count = roster.values.reduce(0) { $0 + $1.count }
            if count > bestCount {
                best = request
                bestCount = count
                bestDays = days
            }
        }
        guard let best, best.hasDateParameter else { return [] }
        // 接口一次只给一天（手机版「值班查看」）：逐天取前一周到后三周（跳过翻页已抓到的天与重复请求）
        if bestDays.count == 1, let base = bestDays.first {
            let today = DayKey.today
            var seen = capturedKeys
            return (-7...21).map { today.adding(days: $0) }
                .filter { $0 != base && !capturedDays.contains($0) }
                .compactMap { day -> CapturedRequest? in
                    let shifted = best.shifted(days: calendarDays(from: base, to: day))
                    return seen.insert(requestDedupKey(shifted)).inserted ? shifted : nil
                }
        }
        // 按周的：以「这一条是哪一周」为准换算到本周，再取前一周、后三周（跳过已抓到的请求）
        let base = weekOffset(of: bestDays)
        var seen = capturedKeys
        return [-7, 0, 7, 14, 21].map { base + $0 }.filter { $0 != 0 }.compactMap { delta -> CapturedRequest? in
            let shifted = best.shifted(days: delta)
            return seen.insert(requestDedupKey(shifted)).inserted ? shifted : nil
        }
    }

    private static func requestDedupKey(_ req: CapturedRequest) -> String {
        "\(req.method.uppercased())|\(req.url)|\(req.requestBody ?? "")"
    }

    /// 判断排班接口返回体是否为有效业务 JSON（拦截 HTTP 200 但 code != 0/200 或 success/ok == false 的错误包，避免误清空 covered 窗口内旧排班）
    static func isValidScheduleJSON(_ body: String) -> Bool {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return false }
        if obj is [Any] { return true }
        guard let dict = obj as? [String: Any] else { return false }
        if let ok = dict["ok"] as? Bool, !ok { return false }
        if let success = dict["success"] as? Bool, !success { return false }
        if let code = dict["code"] as? Int, code != 0, code != 200 { return false }
        if let codeStr = dict["code"] as? String,
           let codeInt = Int(codeStr.trimmingCharacters(in: .whitespacesAndNewlines)),
           codeInt != 0, codeInt != 200 { return false }
        if let status = dict["status"] as? Int, status >= 400 { return false }
        if let err = dict["error"] as? String, !err.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if dict["error"] is [String: Any] { return false }
        return true
    }

    /// 一条接口回复里的全员排班：一人一条的、一天一行各岗位一列的（网站的周表）都认，
    /// 不然周表接口选不上，后台同步就不会去取前后几周
    private static func teamRoster(_ body: String, reference: DayKey, matcher: ShiftMatcher) -> Roster {
        let rows = RosterExtractor.fromJSON(body, reference: reference, matcher: matcher)
        return rows.isEmpty ? SiteAPI.parse([body], reference: reference, matcher: matcher).roster : rows
    }

    /// 这批日子所在的周离本周有几天（本周 = 0；上一周的数据 = 7，要往后推 7 天才是本周）。
    /// 按周一作为一周起点计算整周偏移，避免周一/周日边界差 7 天。
    private static func weekOffset(of days: Set<DayKey>) -> Int {
        guard let first = days.min() else { return 0 }
        var cal = Calendar.app
        cal.firstWeekday = 2
        let todayStart = cal.dateInterval(of: .weekOfYear, for: DayKey.today.date(calendar: cal, hour: 12))?.start
            ?? DayKey.today.date(calendar: cal, hour: 12)
        let firstStart = cal.dateInterval(of: .weekOfYear, for: first.date(calendar: cal, hour: 12))?.start
            ?? first.date(calendar: cal, hour: 12)
        let diff = cal.dateComponents([.day], from: firstStart, to: todayStart).day ?? 0
        return (diff / 7) * 7
    }

    private static func calendarDays(from a: DayKey, to b: DayKey) -> Int {
        Calendar.app.dateComponents([.day], from: a.date(calendar: .app, hour: 12), to: b.date(calendar: .app, hour: 12)).day ?? 0
    }

    /// 从网页文字和接口数据里收集全员排班与各组说明。
    private static func collect(texts: [String], json: [String], reference: DayKey, matcher: ShiftMatcher)
        -> (Roster, [String: String], [String: Int]) {
        var roster: Roster = [:]
        var notes: [String: String] = [:]
        var rest: [String: Int] = [:]
        for body in json {
            RosterExtractor.merge(RosterExtractor.fromJSON(body, reference: reference, matcher: matcher), into: &roster)
            notes.merge(GroupNotes.fromJSON(body, matcher: matcher)) { _, n in n }
        }
        for text in texts {
            RosterExtractor.merge(RosterExtractor.fromTable(text, reference: reference, matcher: matcher), into: &roster)
            RosterExtractor.merge(RosterExtractor.fromCards(text, reference: reference, matcher: matcher), into: &roster)
            notes.merge(GroupNotes.fromText(text, reference: reference, matcher: matcher)) { _, n in n }
            rest.merge(RosterExtractor.restBalances(text, matcher: matcher)) { first, _ in first }
        }
        return (roster, notes, rest)
    }

    /// 取回排班。
    /// viaWeb = true：在内置浏览器里打开排班页面（自动登录）。能认出网页背后的数据接口时，
    /// 直接用这个接口再取后面 weeksAhead 周的数据；认不出就照旧读网页上显示的内容。
    /// viaWeb = false：直接下载（CSV / ICS 日历订阅 / JSON 文件）。
    @MainActor
    static func fetchSchedule(urlString: String, username: String, password: String, viaWeb: Bool,
                              includeRoster: Bool = true, pageThroughRoster: Bool = true,
                              parser: ScheduleParser, aliases: [String], matcher: ShiftMatcher,
                              preferredAPI: String?, weeksAhead: Int = 3) async throws -> Outcome {
        if viaWeb, let url = webURL(urlString) {
            let reference = parser.reference
            var found: APIDiscovery.Found?
            let rosterWeeks: ([CapturedRequest]) -> [CapturedRequest] = { captured in
                rosterRequests(in: captured, reference: reference, matcher: matcher)
            }
            let page = try await WebPageLoader.load(
                url: url, username: username, password: password, extraTabs: includeRoster ? ["值班查看"] : [],
                // 「值班查看」默认在今天：直接往后翻 14 天，前面一周由接口回放补齐，避免先退 7 天再重复翻回 7 天白白浪费一半时间
                // 后台时间有限：不一页页翻，只靠下面的接口补取各天/各周
                pager: includeRoster && pageThroughRoster ? [(label: "下一天", steps: 14)] : [],
                afterTabs: rosterWeeks,
                // 后台、快捷指令里只有约 30 秒
                timeBudget: includeRoster && pageThroughRoster ? nil : 20) { captured in
                found = APIDiscovery.find(in: captured, preferred: preferredAPI, aliases: aliases,
                                          matcher: matcher, reference: reference)
                guard let f = found, f.request.hasDateParameter, weeksAhead > 0 else { return [] }
                return (1...weeksAhead).map { f.request.shifted(days: 7 * $0) }
            }
            let texts = ([page.html] + page.extraHTML).map(HTMLText.toText)
            let bodies: [String] = page.captured.map { $0.body } + page.replies + page.extraReplies
            let (roster, notes, rest) = collect(texts: texts, json: bodies,
                                                reference: reference, matcher: matcher)
            let fields = APIFieldInspector.summarize(page.captured)
            // 接口里的每周排班表（一格里几个人都读），比网页文字准：盖过网页读到的
            let site = SiteAPI.parse(bodies, reference: reference, matcher: matcher)
            var fullRoster = roster
            RosterExtractor.merge(site.roster, into: &fullRoster)
            if let f = found, !f.entries.isEmpty {
                var entries = f.entries
                // 每一段（本周、后面各周）各自的日期范围；没取到的那一周不算，原来的排班保留
                func span(_ e: [DayKey: String]) -> Set<DayKey> {
                    guard let lo = e.keys.min(), let hi = e.keys.max() else { return [] }
                    return ParseResult.days(in: lo...hi, calendar: .app)
                }
                // 用请求里的日期范围（比如整一周）；请求里看不出来时用读到的首尾日期
                func window(_ request: CapturedRequest, _ e: [DayKey: String]) -> Set<DayKey> {
                    if let w = request.dateWindow, w.lowerBound != w.upperBound {
                        let days = ParseResult.days(in: w, calendar: .app)
                        if days.count <= 62, (e.isEmpty || Set(e.keys).isSubset(of: days)) { return days }
                    }
                    return span(e)
                }
                var covered = window(f.request, f.entries)
                for (i, reply) in page.replies.enumerated() {
                    let more = JSONScheduleExtractor.extract(reply, aliases: aliases, matcher: matcher, reference: reference)
                    for (day, value) in more where entries[day] == nil { entries[day] = value }
                    if i < page.replyRequests.count {
                        // 即使某周回复中我的班次全部被清空（more 为空），只要接口返回了有效业务 JSON（排除 HTTP 200 错误包）且请求带有明确日期窗口，也纳入 covered 以同步删除旧班
                        if !more.isEmpty || isValidScheduleJSON(reply) {
                            covered.formUnion(window(page.replyRequests[i], more))
                        }
                    } else {
                        covered.formUnion(span(more))
                    }
                }
                return Outcome(result: ParseResult(entries: entries, format: .api, coveredDays: covered),
                               apiSignature: f.request.signature,
                               roster: fullRoster, groupNotes: notes, restBalance: rest, apiFields: fields, site: site)
            }
            if HTMLText.looksLikeLoginPage(page.html) { throw SyncError.needsLogin }
            return Outcome(result: try parser.parse(texts[0]), apiSignature: nil, roster: fullRoster, groupNotes: notes,
                           restBalance: rest, apiFields: fields, site: site)
        }
        let text = try await fetchText(urlString: urlString, username: username, password: password)
        let (roster, notes, rest) = collect(texts: [text], json: [text], reference: parser.reference, matcher: matcher)
        return Outcome(result: try parser.parse(text), apiSignature: nil, roster: roster, groupNotes: notes, restBalance: rest)
    }

    struct DesktopNotes: Sendable {
        var notes: [String: String]
        /// 电脑版周表里的全员排班（往前翻了几周）
        var roster: Roster = [:]
        /// 人名后括号里的待休天数（本周那一页）
        var restBalance: [String: Int] = [:]
        /// 每一周表上每一天人名后的待休天数（往前翻的几周都有）：人名 → 日期 → 天数
        var restByDay: [String: [DayKey: Int]] = [:]
        /// 电脑版抓包接口里顺带解析出的人员、公告、固定遥测与周表信息
        var site = SiteAPI.Result()
        var url: String
        /// 没读到时的原因和页面文字（给「设置 › 各组工作内容」排查用）
        var reason: String?
        var pageText: String
    }

    /// 电脑版「值班查看」的地址：同一个网站的 #/duty。
    static func desktopDutyURL(from urlString: String) -> URL? {
        guard let url = webURL(urlString), var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        c.path = "/"
        c.query = nil
        c.fragment = "/duty"
        return c.url
    }

    /// 网页里的各组说明（电脑版表格 / 「组A」加说明的文字）。
    static func groupNotes(fromHTML html: String, reference: DayKey) -> [String: String] {
        let notes = GroupNotes.fromDesktopHTML(html)
        return notes.isEmpty ? GroupNotes.fromText(HTMLText.toText(html), reference: reference) : notes
    }

    /// 用电脑版打开「值班查看」：读上面各组的工作内容，再点「上一周」往前翻 weeksBack 周读全员排班。
    /// weeksBack == 0 时只读当前页的各组工作内容（2–4 秒完成），供下拉刷新与前台快刷使用。
    /// 网页背后的数据接口带日期参数时，也直接用接口取前几周，翻页失败也能拿到。
    @MainActor
    static func fetchDesktopGroupNotes(urlString: String, overrideURL: String, username: String, password: String,
                                       reference: DayKey, matcher: ShiftMatcher, weeksBack: Int = 9,
                                       timeBudget: TimeInterval? = nil) async -> DesktopNotes {
        let custom = overrideURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let dutyURL = custom.isEmpty ? desktopDutyURL(from: urlString) : webURL(custom) else {
            return DesktopNotes(notes: [:], url: custom, reason: "网址不正确", pageText: "")
        }
        let history: ([CapturedRequest]) -> [CapturedRequest] = { captured in
            weeksBack > 0 ? historyRequests(in: captured, reference: reference, matcher: matcher, weeksBack: weeksBack) : []
        }
        let page: WebPageLoader.Page
        do {
            // weeksBack == 0 时仅加载当前页（不翻页、不补抓历史周），几秒内即可拿回最新各组工作内容
            page = try await WebPageLoader.load(url: dutyURL, username: username, password: password,
                                                extraTabs: weeksBack > 0 ? [""] : [],
                                                pager: weeksBack > 0 ? [(label: "上一周", steps: weeksBack)] : [],
                                                afterTabs: history, desktop: true, timeBudget: timeBudget, replay: { _ in [] })
        } catch {
            return DesktopNotes(notes: [:], url: dutyURL.absoluteString, reason: "打不开：\(error.localizedDescription)", pageText: "")
        }
        var roster: Roster = [:]
        var notes: [String: String] = [:]
        var rest: [String: Int] = [:]
        var restByDay: [String: [DayKey: Int]] = [:]
        for html in [page.html] + page.extraHTML {
            if weeksBack > 0 {
                rest.merge(RosterExtractor.restBalances(HTMLText.toText(html), matcher: matcher)) { first, _ in first }
                for (name, days) in RestBalanceHistory.fromTable(HTMLText.tablesOnly(html), reference: reference, matcher: matcher) {
                    restByDay[name, default: [:]].merge(days) { first, _ in first }
                }
                RosterExtractor.merge(RosterExtractor.fromDesktopHTML(html, reference: reference, matcher: matcher), into: &roster)
            }
            if notes.isEmpty { notes = groupNotes(fromHTML: html, reference: reference) }
        }
        let capturedBodies = page.captured.map(\.body) + page.extraReplies
        let site = SiteAPI.parse(capturedBodies, reference: reference, matcher: matcher)
        if weeksBack > 0 {
            for body in capturedBodies {
                RosterExtractor.merge(RosterExtractor.fromJSON(body, reference: reference, matcher: matcher), into: &roster)
            }
            RosterExtractor.merge(site.roster, into: &roster)
        }
        if notes.isEmpty {
            for body in capturedBodies {
                let jsonNotes = GroupNotes.fromJSON(body, matcher: matcher)
                if !jsonNotes.isEmpty { notes.merge(jsonNotes) { _, n in n } }
            }
        }
        // 周表每天一行，人名后的数字是那天的：现在的待休取今天及以前最近一天的，
        // 不取页面上第一个出现的（那是周一的旧数字，会把同步刚读到的新数字盖掉）
        for (name, days) in restByDay {
            if let latest = days.filter({ $0.key <= reference }).max(by: { $0.key < $1.key }) { rest[name] = latest.value }
        }
        let text = HTMLText.toText(page.html)
        var reason: String?
        if notes.isEmpty {
            reason = HTMLText.looksLikeLoginPage(page.html) ? "停在了登录页（自动登录没成功）"
                : text.contains("组A") ? "页面上有「组A」，但没认出说明的位置"
                : "页面上没有「组A」等字样，可能不是电脑版「值班查看」页面"
        }
        return DesktopNotes(notes: notes, roster: roster, restBalance: rest, restByDay: restByDay, site: site,
                            url: page.url ?? dutyURL.absoluteString, reason: reason, pageText: String(text.prefix(6000)))
    }

    /// 全员排班接口往前取 weeksBack 周（以及后面三周）。
    private static func historyRequests(in captured: [CapturedRequest], reference: DayKey, matcher: ShiftMatcher,
                                        weeksBack: Int) -> [CapturedRequest] {
        var best: CapturedRequest?
        var bestCount = 0
        var bestDays = Set<DayKey>()
        var capturedKeys = Set<String>()
        for request in captured where (200..<300).contains(request.status) {
            capturedKeys.insert(requestDedupKey(request))
            let roster = teamRoster(request.body, reference: reference, matcher: matcher)
            let count = roster.values.reduce(0) { $0 + $1.count }
            if count > bestCount {
                best = request
                bestCount = count
                bestDays = Set(roster.values.flatMap(\.keys))
            }
        }
        guard let best, best.hasDateParameter, bestDays.count > 1 else { return [] }
        // 翻页后最多的那一条可能是好几周前的：先换算到本周，再往前 weeksBack 周、往后三周（跳过翻页已抓到的请求）
        let base = weekOffset(of: bestDays)
        let back = weeksBack > 0 ? (1...weeksBack).map { -7 * $0 } : []
        var seen = capturedKeys
        return (back + [0, 7, 14, 21]).map { base + $0 }.filter { $0 != 0 }.compactMap { delta -> CapturedRequest? in
            let shifted = best.shifted(days: delta)
            return seen.insert(requestDedupKey(shifted)).inserted ? shifted : nil
        }
    }

    private static func webURL(_ urlString: String) -> URL? {
        let s = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    /// 直接下载排班文件并转成文字（网页会先转换成表格文字）。
    static func fetchText(urlString: String, username: String, password: String) async throws -> String {
        var s = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("webcal://") { s = "https://" + s.dropFirst("webcal://".count) }
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw SyncError.badURL
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if !username.isEmpty {
            let token = Data("\(username):\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 || http.statusCode == 403 { throw SyncError.needsLogin }
            guard (200..<300).contains(http.statusCode) else { throw SyncError.http(http.statusCode) }
        }
        guard let text = decode(data) else { throw SyncError.undecodable }

        if HTMLText.looksLikeHTML(text) {
            if HTMLText.looksLikeLoginPage(text) { throw SyncError.needsLogin }
            return HTMLText.toText(text)
        }
        return text
    }

    /// 先按 UTF-8 解码，失败再试 GB18030（很多国内系统导出的 CSV 是这个编码）。
    static func decode(_ data: Data) -> String? {
        if let s = String(data: data, encoding: .utf8) { return s }
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: gb))
    }
}

enum BackgroundRefresh {
    static let identifier = "com.kriswu.shiftreminder.refresh"

    /// 请求系统找机会在后台刷新排班（最早 1 小时后，或下一次要发微信提醒的时间，取较早者）。
    /// 具体何时执行由 iOS 根据使用习惯决定。
    static func schedule(notBefore next: Date? = nil) {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        let hour = Date(timeIntervalSinceNow: 3600)
        request.earliestBeginDate = next.map { min($0, hour) } ?? hour
        try? BGTaskScheduler.shared.submit(request)
    }
}
