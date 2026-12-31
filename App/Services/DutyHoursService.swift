import Foundation
import CryptoKit

private typealias HoursError = DutyHoursCollection.Failure

extension DutyHoursCollection {
    #if HOURS_CLOUDBASE_TRIAL
    static func renewalWarning(now: Date = Date()) -> String? {
        let remaining = DutyHoursWeChat.deadlineLimit.timeIntervalSince(now)
        guard remaining <= 31 * 86400 else { return nil }
        if remaining <= 60 {
            return "已到本版的微信收表截止上限。请先核对已有任务并保存归档，联系管理员确认测试服务期限。"
        }
        return "本版微信收表最晚可选北京时间 2027 年 5 月 28 日 23:59。请核对腾讯云实际期限，提前备份已结束的任务。"
    }
    #endif
}

#if HOURS_CLOUDBASE_TRIAL
private enum DutyHoursWeChat {
    static let deadlineLimit = Date(timeIntervalSince1970: 1_811_520_000) // 2027-05-29 00:00 Asia/Shanghai
    static var invalidDeadline: DutyHoursConnection.Problem {
        .init(errorDescription: "请选择未来 180 天内的截止时间。微信体验环境最晚可选北京时间 2027 年 5 月 28 日 23:59。")
    }

    static func base() throws -> String {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "DutyHoursWeChatURL") as? String,
              value == "https://causal-kiwi-d1gnar819bb5e9a9b-1302433079.ap-shanghai.app.tcloudbase.com/collect"
        else { throw DutyHoursConnection.Problem(errorDescription: "微信填报地址未配置，请联系管理员检查测试包。") }
        return value
    }

    struct Authorization: Encodable {
        let action: String
        let id: String
        let digest: String
    }

    struct Receipt: Decodable {
        let id: String
        let migrated: Bool
    }

    struct Ticket: Decodable {
        let grant: String
        var valid: Bool {
            guard grant.utf8.count <= 1024 else { return false }
            let parts = grant.split(separator: ".", omittingEmptySubsequences: false)
            return parts.count == 2 && parts.allSatisfy { part in
                !part.isEmpty && part.utf8.allSatisfy {
                    (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
                }
            }
        }
    }
}
#endif

struct DutyHoursImport: Sendable {
    let workbook: DutyHoursWorkbook
    let file: Data
    let name: String
    var people: Int { Set(workbook.lines.map(\.employeeID)).count }
    var digest: String { DutyHoursFiles.hash(file) }

    init(url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.pathExtension.lowercased() == "xlsx",
              let handle = try? FileHandle(forReadingFrom: url) else { throw HoursError.badFile }
        defer { try? handle.close() }
        let limit = 8 * 1024 * 1024
        guard let data = try handle.read(upToCount: limit + 1), data.count <= limit else { throw HoursError.badFile }
        file = data
        name = url.lastPathComponent
        workbook = try DutyHoursWorkbook(data: data)
        let groups = Dictionary(grouping: workbook.lines, by: \.employeeID)
        guard (1...12).contains(workbook.months.count), (1...200).contains(groups.count),
              workbook.lines.count <= 3000, groups.values.allSatisfy({ $0.count <= 200 }) else {
            throw HoursError.limit
        }
        guard groups.values.allSatisfy({ Set($0.map(\.name)).count == 1 }),
              workbook.lines.allSatisfy({ !$0.employeeID.contains(":") && !$0.name.contains(":") })
        else { throw HoursError.mismatch }
    }
}

enum DutyHoursFiles {
    static func deadlines(from start: Date, weChat: Bool) -> ClosedRange<Date> {
        var end = Date().addingTimeInterval(179 * 86400)
        #if HOURS_CLOUDBASE_TRIAL
        if weChat { end = min(end, DutyHoursWeChat.deadlineLimit.addingTimeInterval(-60)) }
        #endif
        return start...max(start, end)
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private static func randomID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    static func prepare(_ source: DutyHoursImport, deadline: Date, scope: String) throws -> DutyHoursCollection {
        #if HOURS_CLOUDBASE_TRIAL
        guard deadline < DutyHoursWeChat.deadlineLimit else { throw DutyHoursWeChat.invalidDeadline }
        _ = try DutyHoursWeChat.base()
        let useWeChat: Bool? = true
        #else
        let useWeChat: Bool? = nil
        #endif
        guard deadline.timeIntervalSinceNow > 0, deadline.timeIntervalSinceNow < 180 * 86400 else {
            throw HoursError.deadline
        }
        let id = randomID()
        let secret = SymmetricKey(size: .bits256).withUnsafeBytes { hash(Data($0)) }
        var people: [DutyHoursCollection.Participant] = []
        var members: [DutyHoursCollection.Invitation.Entry] = []
        let groups = Dictionary(grouping: source.workbook.lines, by: \.employeeID)
        for group in groups.values.sorted(by: { ($0.first?.row ?? 0) < ($1.first?.row ?? 0) }) {
            guard let first = group.first else { throw HoursError.mismatch }
            let ref = randomID()
            let suffix = [secret, first.name, first.employeeID].joined(separator: ":")
            let proof = hash(Data(("proof:" + suffix).utf8))
            let key = SymmetricKey(data: SHA256.hash(data: Data(("key:" + suffix).utf8)))
            let projects = group.map { ["code": $0.projectID, "title": $0.projectName] }
            let json = try JSONEncoder().encode(projects)
            guard let combined = try AES.GCM.seal(json, using: key).combined else { throw HoursError.local }
            let box = combined.base64EncodedString()
            guard box.utf8.count <= 256 * 1024 else { throw HoursError.limit }
            members.append(.init(ref: ref, proof: proof, box: box, count: group.count))
            people.append(.init(id: ref, name: first.name, employeeID: first.employeeID, rows: group.map(\.row)))
        }
        let invitation = DutyHoursCollection.Invitation(id: id, months: source.workbook.months,
                                                        deadline: Int(deadline.timeIntervalSince1970), members: members)
        guard try JSONEncoder().encode(invitation).count <= 1_500_000 else { throw HoursError.limit }
        var item = DutyHoursCollection(invitation: invitation, participants: people, created: Date(),
                                      digest: source.digest, originalName: source.name, useWeChat: useWeChat)
        try item.index(source.workbook)
        let folder = try directory(scope)
        let original = folder.appendingPathComponent(id + ".xlsx")
        // Persist the exact encrypted create payload first. A lost HTTP response
        // must not create a second collection or invalidate a shared link.
        do {
            try source.file.write(to: original, options: [.atomic, .completeFileProtection])
            guard Keychain.setConnectorToken(secret, for: keyID(scope, id)) else { throw HoursError.local }
            try save(item, scope: scope)
        } catch {
            try? FileManager.default.removeItem(at: original)
            Keychain.setConnectorToken("", for: keyID(scope, id))
            throw HoursError.local
        }
        return item
    }

    static func keyID(_ scope: String, _ id: String) -> String { "department.hours." + scope + "." + id }

    private static func directory(_ scope: String, create: Bool = true) throws -> URL {
        let fm = FileManager.default
        var url = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                             appropriateFor: nil, create: create).appendingPathComponent("DutyHours/" + scope, isDirectory: true)
        guard create else { return url }
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        var attr = URLResourceValues()
        attr.isExcludedFromBackup = true
        try url.setResourceValues(attr)
        return url
    }

    #if HOURS_CLOUDBASE_TRIAL
    /// Only show a legacy option for the current wallet and department.
    /// Opening the directory still requires live legacy authorization.
    @MainActor
    static func hasLegacyDirectory(for department: String) -> Bool {
        let store = WuMindStore.shared
        guard WuMindIdentityPolicy.isWallet(store.managedAccountID),
              let base = WuMindGatewayConfiguration.bundledAddress(), base == store.gatewayBaseURL
        else { return false }
        let scope = hash(Data([base, store.managedAccountID, department].joined(separator: "\u{0}").utf8))
        guard let dir = try? directory(scope, create: false) else { return false }
        return FileManager.default.fileExists(atPath: dir.path)
    }
    #endif

    static func load(_ scope: String) throws -> (items: [DutyHoursCollection], history: [DutyHoursSavedHistory], unavailable: Int) {
        // Only examine the authenticated scope. Checking history must not
        // create an empty account directory or hide a file protection error.
        let names: [URL]
        do {
            names = try FileManager.default.contentsOfDirectory(
                at: directory(scope, create: false), includingPropertiesForKeys: nil
            )
        } catch CocoaError.fileReadNoSuchFile {
            return ([], [], 0)
        } catch {
            throw HoursError.local
        }
        var items: [DutyHoursCollection] = []
        let records = Set(names.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent })
        var unavailable = names.filter {
            $0.pathExtension == "xlsx" && !records.contains($0.deletingPathExtension().lastPathComponent)
        }.count
        for url in names where url.pathExtension == "json" {
            do {
                let item = try JSONDecoder().decode(DutyHoursCollection.self, from: Data(contentsOf: url))
                #if !HOURS_CLOUDBASE_TRIAL
                // Keep test records on disk. Never open or reroute them in a release build.
                guard item.useWeChat != true else { throw HoursError.local }
                #endif
                guard item.id + ".json" == url.lastPathComponent, item.id.count == 32,
                      item.id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
                else { throw HoursError.local }
                items.append(try item.restored())
            } catch {
                // Keep originals untouched. A single damaged record must not hide the others.
                unavailable += 1
            }
        }
        var history = [DutyHoursSavedHistory]()
        for url in names where url.pathExtension == "hoursHistory" {
            do {
                let value = try readHistory(url, scope: scope)
                if !items.contains(where: { $0.id == value.id }) { history.append(value) }
            } catch { unavailable += 1 }
        }
        return (items.sorted { $0.created > $1.created }, history, unavailable)
    }

    static func save(_ item: DutyHoursCollection, scope: String) throws {
        let file = try directory(scope).appendingPathComponent(item.id + ".json")
        try JSONEncoder().encode(item).write(to: file, options: [.atomic, .completeFileProtection])
    }

    static func remove(_ item: DutyHoursCollection, scope: String) throws {
        let dir = try directory(scope)
        for ext in [".xlsx", ".json"] {
            let url = dir.appendingPathComponent(item.id + ext)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
        Keychain.setConnectorToken("", for: keyID(scope, item.id))
    }

    static func readOriginal(_ item: DutyHoursCollection, scope: String) throws -> DutyHoursWorkbook {
        let file = try directory(scope).appendingPathComponent(item.id + ".xlsx")
        let data = try Data(contentsOf: file)
        guard hash(data) == item.digest else { throw HoursError.mismatch }
        return try DutyHoursWorkbook(data: data)
    }

    static func export(_ item: DutyHoursCollection, scope: String, kind: DutyHoursCollection.ExportKind) throws -> URL {
        let workbook = try readOriginal(item, scope: scope)
        let output = try item.exportWorkbook(workbook, kind: kind)
        let name = item.awaitingTransfer ? "本机记录_" + item.invitationPeriod + "工时.xlsx" : item.deliveryName
        return try temporaryExport(output, name: name)
    }

    #if HOURS_CLOUDBASE_TRIAL
    static func exportTrial(_ trial: DutyHoursTrialReport) throws -> URL {
        try temporaryExport(trial.export(), name: "模拟试填_\(trial.snapshot.count)人共39人.xlsx")
    }
    #endif

    private static func temporaryExport(_ output: Data, name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DutyHours-" + randomID(), isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        do {
            try output.write(to: url, options: [.atomic, .completeFileProtection])
            guard try Data(contentsOf: url, options: .mappedIfSafe) == output else { throw HoursError.local }
            return url
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw HoursError.local
        }
    }
}

private final class DutyHoursNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

#if HOURS_CLOUDBASE_TRIAL
/// Lives only for the current local admin login. The first successful exchange
/// discards the credential. A new department or expired ticket needs a fresh login.
@MainActor
final class DutyHoursPasswordSession {
    private var credential: Data?
    private var issued: (owner: String, ticket: DutyHoursAdminAccess.Ticket)?
    private let started = ProcessInfo.processInfo.systemUptime
    private var exchanging = false

    init(credential: Data) { self.credential = credential }

    func authorization(owner: String, exchange: (URLRequest) async throws -> Data) async throws -> String {
        if let issued {
            guard owner == issued.owner,
                  issued.ticket.usable(at: Int(Date().timeIntervalSince1970)) else { throw HoursError.permission }
            return "Hours " + issued.ticket.token
        }
        guard let credential, credential.count == 32, ProcessInfo.processInfo.systemUptime - started < 1800,
              let url = URL(string: DutyHoursAdminAccess.origin + "/v1/hours/admin-session") else {
            throw HoursError.permission
        }
        guard !exchanging else {
            throw DutyHoursConnection.Problem(errorDescription: "正在确认管理员身份，请稍后重试。")
        }
        exchanging = true
        defer { exchanging = false }
        var login = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        login.httpMethod = "POST"
        login.httpShouldHandleCookies = false
        login.setValue("application/json", forHTTPHeaderField: "Content-Type")
        login.httpBody = try JSONEncoder().encode([
            "proof": credential.map { String(format: "%02x", $0) }.joined(), "owner": owner
        ])
        let response = try await exchange(login)
        try Task.checkCancellation()
        guard response.count <= 2048,
              let ticket = try? JSONDecoder().decode(DutyHoursAdminAccess.Ticket.self, from: response),
              ticket.usable(at: Int(Date().timeIntervalSince1970)) else { throw HoursError.server }
        self.credential = nil
        issued = (owner, ticket)
        return "Hours " + ticket.token
    }
}
#endif

struct DutyHoursConnection: Sendable {
    let origin: String
    let scope: String
    // Archives are portable with the recovery code and the approved department
    // login. Live submissions remain scoped to the original device.
    let archiveScope: String
    #if HOURS_CLOUDBASE_TRIAL
    private let passwordSession: DutyHoursPasswordSession?
    private let expireLogin: @MainActor @Sendable () -> Void
    #endif
    private let session: UUID
    private let token: String
    private let stillAuthorized: @MainActor @Sendable () -> Bool

    @MainActor
    init(department: String, workspace: WeeklyPlannerWorkspace, legacy: Bool = false) throws {
        guard let login = workspace.app.dutyAdminLoginID,
              workspace.hoursDepartmentID == department else { throw HoursError.permission }
        let epoch = workspace.weeklyPlannerSessionEpoch
        stillAuthorized = { [weak workspace] in
            guard let workspace else { return false }
            return workspace.app.dutyAdminLoginID == login && workspace.weeklyPlannerSessionEpoch == epoch
                && workspace.hoursDepartmentID == department
        }
        #if HOURS_CLOUDBASE_TRIAL
        expireLogin = { [weak workspace] in workspace?.app.expireHoursLogin(login) }
        if !legacy {
            guard !AppStore.isDemo, !AppAccountManager.shared.isExternalRestricted,
                  let current = workspace.app.dutyHoursSession,
                  WuMindGatewayConfiguration.bundledAddress() == DutyHoursAdminAccess.origin
            else { throw HoursError.permission }
            origin = DutyHoursAdminAccess.origin
            passwordSession = current
            session = login
            token = ""
            scope = try Keychain.dutyHoursDeviceOwner(origin: DutyHoursAdminAccess.origin, department: department)
            archiveScope = DutyHoursFiles.hash(Data(["duty-admin-v1", DutyHoursAdminAccess.origin, department]
                .joined(separator: "\u{0}").utf8))
            return
        }
        passwordSession = nil
        #endif
        let store = WuMindStore.shared
        guard let base = WuMindGatewayConfiguration.bundledAddress(), base.hasPrefix("https://"),
              base == store.gatewayBaseURL else { throw HoursError.server }
        guard let credential = store.managedSessionToken, !credential.isEmpty, !store.managedAccountID.isEmpty
        else { throw HoursError.account }
        origin = base
        token = credential
        session = store.managedSessionID
        scope = DutyHoursFiles.hash(Data([base, store.managedAccountID, department].joined(separator: "\u{0}").utf8))
        archiveScope = scope
    }

    @MainActor
    func validate() throws {
        guard stillAuthorized(), !AppStore.isDemo, !AppAccountManager.shared.isExternalRestricted else {
            throw HoursError.permission
        }
        #if HOURS_CLOUDBASE_TRIAL
        if passwordSession != nil {
            guard origin == WuMindGatewayConfiguration.bundledAddress() else { throw HoursError.server }
            return
        }
        #endif
        guard !AppStore.isDemo, !AppAccountManager.shared.isExternalRestricted,
              WuMindStore.shared.managedSessionID == session,
              WuMindStore.shared.managedSessionToken == token,
              WuMindStore.shared.gatewayBaseURL == origin else { throw HoursError.account }
    }

    /// Only isolated Testing builds can request an online form. Probe without
    /// credentials or form fields first, since older collectors have no tools table.
    func departmentToolRequest(_ operation: String, id: UUID, body: Data) async throws -> Data {
        let unavailable = Problem(errorDescription: "小应用微信测试服务尚未就绪。可在本机填写，或分享离线表单并导入回执。")
        #if HOURS_CLOUDBASE_TRIAL
        try await validate()
        guard passwordSession != nil else { throw HoursError.permission }
        let task = id.uuidString.lowercased()
        let base = try DutyHoursWeChat.base() + "/tools/"
        guard let url = URL(string: base + "ready"),
              let action = ["publish":"create", "list":"status", "close":"close"][operation],
              body.count <= 262144,
              let input = try JSONSerialization.jsonObject(with: body) as? [String:Any],
              input["id"] as? String == task else { throw HoursError.local }
        let message: [String:Any] = ["kind":"department-tool-v1", "operation":operation, "payload":input]
        let data = try JSONSerialization.data(withJSONObject: message, options: [.sortedKeys])
        var probe = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        probe.httpShouldHandleCookies = false
        do {
            let result = try await transport(probe, action: "tool-ready", collecting: true)
            guard result.count < 128, (try? JSONDecoder().decode([String:String].self, from: result))?["kind"] == "department-tool-v1"
            else { throw unavailable }
        } catch {
            try Task.checkCancellation()
            try await validate()
            throw unavailable
        }
        let result = try await collect(action: action, id: task.replacingOccurrences(of: "-", with: ""),
                                       body: data, tool: operation)
        guard result.count <= 8388608, let reply = try JSONSerialization.jsonObject(with: result) as? [String:Any],
              reply["id"] as? String == task,
              operation != "publish" || reply["url"] as? String == base + task else { throw unavailable }
        return result
        #else
        throw unavailable
        #endif
    }

    @MainActor
    func invitationAddress(_ item: DutyHoursCollection, secret: String) throws -> String {
        try validate()
        func isHex(_ value: String, count: Int) -> Bool {
            value.utf8.count == count && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        guard isHex(item.id, count: 32), isHex(secret, count: 64) else { throw HoursError.local }
        let path = "/" + item.id + "#" + secret
        #if HOURS_CLOUDBASE_TRIAL
        guard !item.awaitingTransfer else { throw Problem(errorDescription: "请先核对腾讯云收表结果，再分享新链接。") }
        return try DutyHoursWeChat.base() + path
        #else
        guard item.useWeChat != true else { throw HoursError.server }
        return origin + "/hours" + path
        #endif
    }

    private struct Action: Encodable {
        let format = 2
        let id: String
        let ref: String?
        let version: Int?
        let deadline: Int?
        let versions: [String: Int]?
    }
    struct Problem: LocalizedError { let errorDescription: String? }

    private struct Enhancement: Encodable {
        struct Entry: Encodable { let ref: String; let infoBox: String }
        let format = 2
        let id: String
        let catalogBox: String
        let members: [Entry]
    }

    private func memberKey(_ person: DutyHoursCollection.Participant, secret: String) -> SymmetricKey {
        let suffix = [secret, person.name, person.employeeID].joined(separator: ":")
        return SymmetricKey(data: SHA256.hash(data: Data(("key:" + suffix).utf8)))
    }

    private struct MemberProjects: Encodable {
        let joined: String
        let departure: String
        let projects: [DutyHoursCollection.Project]
        let recentProjectCodes: [String]?
    }

    private func enhancement(_ item: DutyHoursCollection, rollover: DutyHoursRollover?) throws -> Data {
        guard let secret = Keychain.connectorToken(for: DutyHoursFiles.keyID(scope, item.id)) else {
            throw HoursError.local
        }
        let book = try DutyHoursFiles.readOriginal(item, scope: scope)
        var indexed = item
        try indexed.index(book)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        func seal<T: Encodable>(_ value: T, key: SymmetricKey, limit: Int) throws -> String {
            let data = try encoder.encode(value)
            guard let bytes = try AES.GCM.seal(data, using: key).combined else { throw HoursError.local }
            let text = bytes.base64EncodedString()
            guard text.utf8.count <= limit else { throw HoursError.limit }
            return text
        }
        let catalogKey = SymmetricKey(data: SHA256.hash(data: Data(("catalog:" + secret).utf8)))
        let catalog = try seal(book.catalog, key: catalogKey, limit: 1_048_576)
        let suggestions = rollover?.suggestions(for: indexed, catalog: book.recommendationCatalog) ?? [:]
        func makePayload(_ useHistory: Bool) throws -> Data {
            let members = try item.participants.map { person -> Enhancement.Entry in
                guard let profile = indexed.profiles?[person.id] else { throw HoursError.mismatch }
                let content = MemberProjects(joined: profile.joined, departure: profile.departure,
                                             projects: profile.projects, recentProjectCodes: useHistory ? suggestions[person.id] : nil)
                let info = try seal(content, key: memberKey(person, secret: secret), limit: 262_144)
                return .init(ref: person.id, infoBox: info)
            }
            let payload = try encoder.encode(Enhancement(id: item.id, catalogBox: catalog, members: members))
            guard payload.count <= 2_097_152 else { throw HoursError.limit }
            return payload
        }
        // Recommendations must never prevent a valid template from being used.
        do { return try makePayload(!suggestions.isEmpty) }
        catch HoursError.limit where !suggestions.isEmpty { return try makePayload(false) }
    }

    private func decoded(_ bytes: Data, for item: DutyHoursCollection) throws -> DutyHoursCollection {
        let decoder = JSONDecoder()
        var report = try decoder.decode(DutyHoursCollection.Status.self, from: bytes)
        var next = item
        var book: DutyHoursWorkbook?
        if next.profiles == nil {
            let original = try DutyHoursFiles.readOriginal(item, scope: scope)
            try next.index(original)
            book = original
        }
        var catalog: [String: DutyHoursCollection.Project]?
        var savedSecret: String?
        for index in report.members.indices {
            var row = report.members[index]
            row.changes = nil
            row.reviewNotes = nil
            row.unreadable = nil
            defer { report.members[index] = row }
            guard !row.returned, let text = row.extrasBox else { continue }
            guard let person = item.participants.first(where: { $0.id == row.ref }) else { throw HoursError.mismatch }
            if let old = item.submission(person), old.version == row.version, old.extrasBox == text,
               old.values == row.values, old.addedCount == row.addedCount, !old.returned, old.unreadable != true {
                row.changes = old.changes
                row.reviewNotes = old.reviewNotes
                row.unreadable = old.unreadable
                continue
            }
            if savedSecret == nil { savedSecret = Keychain.connectorToken(for: DutyHoursFiles.keyID(scope, item.id)) }
            guard let secret = savedSecret else { throw HoursError.local }
            if catalog == nil && (row.addedCount ?? 0) > 0 {
                let original = try book ?? DutyHoursFiles.readOriginal(item, scope: scope)
                catalog = DutyHoursCollection.lookup(original.catalog)
            }
            do {
                guard let data = Data(base64Encoded: text) else { throw HoursError.mismatch }
                let box = try AES.GCM.SealedBox(combined: data)
                let plain = try AES.GCM.open(box, using: memberKey(person, secret: secret))
                row.changes = try decoder.decode(DutyHoursCollection.Changes.self, from: plain)
                row.reviewNotes = try next.review(row, catalog: catalog ?? [:])
            } catch {
                // One damaged submission must not hide the rest of the department.
                row.changes = nil
                row.unreadable = true
            }
        }
        if item.awaitingTransfer {
            try next.acceptWeChatTransfer(report)
        } else {
            try next.receive(report)
        }
        return next
    }

    private func gatewayRequest(_ action: String, body: Data, timeout: TimeInterval = 30) throws -> URLRequest {
        guard let url = URL(string: origin + "/v1/hours/" + action) else { throw HoursError.server }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        if !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    func update(_ item: DutyHoursCollection, action: String, ref: String? = nil, extensionDate: Date? = nil,
                rollover: DutyHoursRollover? = nil) async throws -> DutyHoursCollection {
        try await validate()
        guard ["create", "enhance", "status", "close", "return", "delete", "extend"].contains(action)
        else { throw HoursError.server }
        #if HOURS_CLOUDBASE_TRIAL
        if item.awaitingTransfer {
            guard action == "status" else {
                throw Problem(errorDescription: "请先完成腾讯云迁移核对。原任务已保留，无需重新建表。")
            }
            return try await relocate(item)
        }
        if action == "extend" {
            guard let date = extensionDate, date < DutyHoursWeChat.deadlineLimit else { throw DutyHoursWeChat.invalidDeadline }
        }
        #else
        guard item.useWeChat != true else { throw HoursError.server }
        #endif
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var versions: [String: Int]?
        if action == "close" {
            guard item.readyForDelivery, let status = item.status else { throw HoursError.unfinished }
            versions = Dictionary(status.members.map { ($0.ref, $0.version) }, uniquingKeysWith: { first, _ in first })
        }
        let command = Action(id: item.id, ref: ref, version: item.status?.members.first { $0.ref == ref }?.version,
                             deadline: action == "close" ? item.status?.deadline : extensionDate.map { Int($0.timeIntervalSince1970) },
                             versions: versions)
        let body: Data
        switch action {
        case "create":
            var invitation = item.invitation
            invitation.format = 2
            body = try encoder.encode(invitation)
        case "enhance": body = try enhancement(item, rollover: rollover)
        default: body = try encoder.encode(command)
        }
        let bytes: Data
        do {
            if item.useWeChat == true {
                #if HOURS_CLOUDBASE_TRIAL
                bytes = try await collect(action: action, id: item.id, body: body)
                #else
                throw HoursError.server
                #endif
            } else {
                bytes = try await send(gatewayRequest(action, body: body), action: action)
            }
        } catch RequestFailure.missing {
            // A never-confirmed create may have failed before reaching the server.
            if action == "delete", item.status == nil { return item }
            throw Problem(errorDescription: "没有找到该任务，请核对创建账号和工时服务版本。")
        }
        if action == "delete" {
            guard (try? JSONDecoder().decode([String: Bool].self, from: bytes))?["ok"] == true else {
                throw HoursError.network
            }
            return item
        }
        let next = try decoded(bytes, for: item)
        if action == "enhance" && !next.enhanced { throw HoursError.upgrade }
        if action == "close" && next.status?.closed != true {
            throw Problem(errorDescription: "服务端尚未确认结束收集，请刷新汇总核对。")
        }
        return next
    }

    // The scoped receipt is informational only. It never unlocks a task or
    // replaces live server verification for a subsequent connection.
    var verifiedAt: Date? { UserDefaults.standard.object(forKey: "hours.lastVerified." + scope) as? Date }

    @MainActor
    private func rememberVerification() throws {
        try Task.checkCancellation()
        try validate()
        UserDefaults.standard.set(Date(), forKey: "hours.lastVerified." + scope)
    }

    /// Confirm the organizer grant before opening any local history or workbook.
    func verifyAccess() async throws {
        let request = try gatewayRequest("access", body: Data("{}".utf8), timeout: 12)
        let bytes = try await send(request, action: "access")
        guard (try? JSONDecoder().decode([String: Bool].self, from: bytes))?["organizer"] == true else {
            throw HoursError.server
        }
        try await rememberVerification()
    }

    private enum RequestFailure: Error { case missing }

    #if HOURS_CLOUDBASE_TRIAL
    /// Only the source service can transfer its authoritative data, including
    /// replies received since the last refresh. Neither the old invitation
    /// secret nor the workbook travels with this request.
    private func relocate(_ item: DutyHoursCollection) async throws -> DutyHoursCollection {
        _ = try DutyHoursWeChat.base()
        let command = Action(id: item.id, ref: nil, version: nil, deadline: nil, versions: nil)
        let body = try JSONEncoder().encode(command)
        do {
            let request = try gatewayRequest("relocate", body: body)
            let receipt = try await send(request, action: "relocate")
            guard receipt.count <= 2048,
                  let accepted = try? JSONDecoder().decode(DutyHoursWeChat.Receipt.self, from: receipt),
                  accepted.id == item.id, accepted.migrated else { throw HoursError.mismatch }
            let status = try await collect(action: "status", id: item.id, body: body)
            return try decoded(status, for: item)
        } catch RequestFailure.missing {
            throw Problem(errorDescription: "未找到可核对的在线任务。请确认原收表账号和保存期限。本机记录已保留，请勿重复建表。")
        } catch HoursError.mismatch {
            throw Problem(errorDescription: "腾讯云汇总和原任务不一致，已保留本机记录。请稍后重试核对。")
        } catch is DecodingError {
            throw Problem(errorDescription: "暂未读回完整的腾讯云汇总，请稍后重试核对。")
        }
    }

    /// Bind the grant to these exact bytes. In particular, never encrypt or
    /// encode a second copy of an enhancement after requesting its grant.
    private func collect(action: String, id: String, body: Data, tool: String? = nil) async throws -> Data {
        let base = try DutyHoursWeChat.base()
        let path = tool.map { "/tools/manage/" + $0 } ?? ("/manage/" + action)
        guard let url = URL(string: base + path) else { throw HoursError.server }
        let payload = DutyHoursWeChat.Authorization(action: action, id: id, digest: DutyHoursFiles.hash(body))
        let proof = try gatewayRequest("wx-grant", body: JSONEncoder().encode(payload), timeout: 12)
        let response = try await send(proof, action: "wx-grant")
        guard response.count <= 2048, let ticket = try? JSONDecoder().decode(DutyHoursWeChat.Ticket.self, from: response),
              ticket.valid else { throw Problem(errorDescription: "无法验证微信收表授权，请重新刷新任务。") }

        // Construct a separate request. Never forward gateway headers, credentials
        // or cookies, follow a redirect or retry a write via a different service.
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(ticket.grant, forHTTPHeaderField: "X-Hours-Grant")
        request.httpBody = body
        return try await transport(request, action: tool.map { "tool-" + $0 } ?? action, collecting: true)
    }

    // Bind each request to this installation's Testing gateway. Do not attach
    // a general-purpose administrator header or look up a legacy unbound key.
    @MainActor
    private func authorizedRequest(_ request: URLRequest, action: String) async throws -> URLRequest {
        try validate()
        if let passwordSession {
            guard DutyHoursAdminAccess.allows(action, url: request.url, method: request.httpMethod, base: origin),
                  request.value(forHTTPHeaderField: "Authorization") == nil else { throw HoursError.server }
            var authorized = request
            do {
                let auth = try await passwordSession.authorization(owner: scope) { login in
                    try await transport(login, action: "admin-session", collecting: false)
                }
                try validate()
                authorized.setValue(auth, forHTTPHeaderField: "Authorization")
                return authorized
            } catch HoursError.permission {
                expireLogin()
                throw HoursError.permission
            }
        }
        guard origin == WuMindGatewayConfiguration.bundledAddress(),
              request.httpMethod == "POST", request.url?.absoluteString == origin + "/v1/hours/" + action,
              ["access", "wx-grant", "relocate"].contains(action),
              let authorization = request.value(forHTTPHeaderField: "Authorization"),
              authorization == "Bearer " + token, let body = request.httpBody else { throw HoursError.server }
        if action == "wx-grant" || action == "relocate" { return request }
        // Named organizers use just their authenticated WuMind session.
        guard let credential = Keychain.wuMindGatewayAdminSecret(for: origin)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !credential.isEmpty else { return request }
        let epoch = String(Int(Date().timeIntervalSince1970))
        let input = ["wumind-hours-v1", epoch, "POST", origin + "/v1/hours/" + action,
                     DutyHoursFiles.hash(Data(authorization.utf8)), DutyHoursFiles.hash(body)].joined(separator: "\n")
        let key = SymmetricKey(data: Data(credential.utf8))
        let signature = HMAC<SHA256>.authenticationCode(for: Data(input.utf8), using: key)
        let proof = signature.map { String(format: "%02x", $0) }.joined()
        var signed = request
        signed.setValue(epoch + "." + proof, forHTTPHeaderField: "X-WuMind-Hours-Proof")
        return signed
    }
    #endif

    private func send(_ request: URLRequest, action: String) async throws -> Data {
        #if HOURS_CLOUDBASE_TRIAL
        let request = try await authorizedRequest(request, action: action)
        #endif
        return try await transport(request, action: action, collecting: false)
    }

    private func transport(_ request: URLRequest, action: String, collecting: Bool) async throws -> Data {
        try await validate()
        try Task.checkCancellation()
        guard let url = request.url else { throw HoursError.server }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let client = URLSession(configuration: config, delegate: DutyHoursNoRedirect(), delegateQueue: nil)
        defer { client.finishTasksAndInvalidate() }
        let (bytes, raw) = try await client.data(for: request)
        try await validate()
        guard let http = raw as? HTTPURLResponse, http.url == url else { throw HoursError.network }
        #if HOURS_CLOUDBASE_TRIAL
        if !collecting && passwordSession != nil {
            if http.statusCode == 401 || http.statusCode == 403 {
                await expireLogin()
                throw HoursError.permission
            }
            if http.statusCode == 429 {
                throw Problem(errorDescription: "验证过于频繁，请稍后再试。")
            }
            if action == "admin-session" && http.statusCode != 200 { throw HoursError.server }
        }
        if collecting {
            if action.hasPrefix("tool-") {
                guard http.value(forHTTPHeaderField: "X-Department-Tools") == "v1" else {
                    throw Problem(errorDescription: "无法确认小应用结果，可稍后重试原表。")
                }
                if http.statusCode == 400 { throw Problem(errorDescription: "请核对表单字段和截止时间。") }
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                throw Problem(errorDescription: "微信收表授权失效，请刷新任务后重试。")
            }
            // An upstream 404 or HTML warning is not confirmation that an
            // unacknowledged task can safely be removed from this device.
            guard http.value(forHTTPHeaderField: "X-Hours-Result") == "collection-v1" else {
                throw Problem(errorDescription: "暂时无法确认微信收表结果，请稍后刷新原任务。")
            }
            if http.statusCode == 400 && (action == "create" || action == "extend") {
                throw DutyHoursWeChat.invalidDeadline
            }
        } else if action == "relocate" && http.statusCode != 200 {
            if [409, 413, 503].contains(http.statusCode) {
                let detail = bytes.count <= 2048 ? (try? JSONDecoder().decode([String: String].self, from: bytes))?["error"] : nil
                if let detail, !detail.isEmpty, detail.count <= 150,
                   detail.rangeOfCharacter(from: .controlCharacters) == nil {
                    throw Problem(errorDescription: detail)
                }
            }
            guard [401, 403, 404, 410, 426, 429].contains(http.statusCode) else {
                throw Problem(errorDescription: "暂未确认腾讯云迁移，请保留原任务并稍后重试核对。")
            }
        } else if action == "wx-grant" && (http.statusCode == 404 || http.statusCode == 503) {
            throw Problem(errorDescription: "微信收表授权服务未就绪，请联系管理员。")
        }
        #endif
        switch http.statusCode {
        case 200...299: break
        case 400 where action == "extend": throw HoursError.deadline
        case 401: throw HoursError.account
        case 403: throw HoursError.organizer
        case 404 where action == "access": throw HoursError.server
        case 503 where action == "access": throw HoursError.server
        case 404: throw RequestFailure.missing
        case 409: throw Problem(errorDescription: "任务状态已变化，请刷新后再操作。")
        case 410: throw Problem(errorDescription: "填报链接已截止或已过期，请刷新查看本机记录。")
        case 413: throw HoursError.limit
        case 426: throw Problem(errorDescription: "填报表已升级，请更新 App 后重新打开原任务。")
        case 429: throw Problem(errorDescription: "操作频繁，请稍后再试。")
        default: throw HoursError.network
        }
        return bytes
    }
}

/// A portable snapshot is never registered as an organizer task. Access to it
/// still needs the same gateway, account and department, plus the recovery code.
extension DutyHoursFiles {
    struct Archive: Codable, Sendable {
        let version: Int
        let date: Date
        let snapshot: DutyHoursCollection
        let original: Data
        let delivery: Data
        let checksum: String
    }

    enum ArchiveError: String, LocalizedError {
        case invalid = "无法打开归档。请核对文件、恢复码和部门账号。旧版归档请在原内置账号任务中打开。"
        case duplicate = "本机已有这份记录，请直接在历史月份中查看。"
        case large = "归档过大，请单独保存原表和汇总 Excel。"
        var errorDescription: String? { rawValue }
    }

    static func recoveryCode() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
    }

    private static func archiveKey(_ value: String) throws -> SymmetricKey {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.utf8.count == 44, let bytes = Data(base64Encoded: raw), bytes.count == 32 else {
            throw ArchiveError.invalid
        }
        return SymmetricKey(data: bytes)
    }

    private static func archiveContext(_ scope: String) -> Data {
        Data(("Yong.Hours.Archive.1." + scope).utf8)
    }

    private static var archiveLimit: Int { 48 * 1024 * 1024 }

    static func archive(_ item: DutyHoursCollection, scope: String, archiveScope: String, code: String) throws -> URL {
        let file = try encryptArchive(item, scope: scope, archiveScope: archiveScope, code: code)
        do {
            // Verify the written bytes with the same import path a new phone
            // will use, including workbook regeneration. Never share on error.
            let restored = try restoreArchive(file, scope: archiveScope, code: code)
            guard restored.snapshot.id == item.id,
                  restored.snapshot.digest == item.digest,
                  restored.snapshot.participants == item.participants,
                  restored.snapshot.count == item.count else { throw ArchiveError.invalid }
            return file
        } catch {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            throw error
        }
    }

    private static func encryptArchive(_ item: DutyHoursCollection, scope: String, archiveScope: String, code: String) throws -> URL {
        let copy = try item.archivalCopy()
        let source = try Data(contentsOf: directory(scope).appendingPathComponent(item.id + ".xlsx"))
        guard hash(source) == copy.digest else { throw HoursError.mismatch }
        let delivery = try copy.exportWorkbook(DutyHoursWorkbook(data: source), kind: copy.exportKind)
        let payload = Archive(version: 1, date: Date(), snapshot: copy, original: source,
                              delivery: delivery, checksum: hash(delivery))
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let bytes = try encoder.encode(payload)
        guard bytes.count + 28 <= archiveLimit else { throw ArchiveError.large }
        let key = try archiveKey(code)
        let sealed = try AES.GCM.seal(bytes, using: key, authenticating: archiveContext(archiveScope))
        guard let data = sealed.combined else { throw HoursError.local }
        return try temporaryExport(data, name: "工时归档_" + item.invitationPeriod + ".yonghours")
    }

    static func restoreArchive(_ url: URL, scope: String, code: String) throws -> Archive {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.pathExtension.lowercased() == "yonghours",
              let file = try? FileHandle(forReadingFrom: url) else { throw ArchiveError.invalid }
        defer { try? file.close() }
        guard let data = try file.read(upToCount: archiveLimit + 1), data.count <= archiveLimit else {
            throw ArchiveError.large
        }
        let key = try archiveKey(code)
        guard let sealed = try? AES.GCM.SealedBox(combined: data),
              let payload = try? AES.GCM.open(sealed, using: key, authenticating: archiveContext(scope)),
              let archive = try? PropertyListDecoder().decode(Archive.self, from: payload),
              archive.version == 1, hash(archive.original) == archive.snapshot.digest,
              hash(archive.delivery) == archive.checksum else { throw ArchiveError.invalid }
        #if !HOURS_CLOUDBASE_TRIAL
        guard archive.snapshot.useWeChat != true else { throw ArchiveError.invalid }
        #endif
        var item = try archive.snapshot.archivalCopy()
        let book = try DutyHoursWorkbook(data: archive.original)
        // Rebuild missing or outdated project metadata from the verified original.
        try item.index(book)
        let generated = try item.exportWorkbook(book, kind: item.exportKind)
        // Only the validated workbook can be extracted, never an arbitrary file.
        guard generated == archive.delivery else { throw ArchiveError.invalid }
        return Archive(version: archive.version, date: archive.date, snapshot: item,
                       original: archive.original, delivery: generated, checksum: archive.checksum)
    }

    static func extract(_ archive: Archive, original: Bool) throws -> URL {
        let label = original ? "原表_" : "归档汇总_"
        return try temporaryExport(original ? archive.original : archive.delivery,
                                   name: label + archive.snapshot.invitationPeriod + ".xlsx")
    }
}

extension DutyHoursFiles {
    // History is a read-only projection. Store only the redacted summary under
    // a fresh, device-only key. Never persist recovery codes or copy a live key.
    private static func historyKey(_ bytes: Data, scope: String) -> String {
        "department.hours.history." + scope + "." + hash(bytes)
    }

    private static func readHistory(_ url: URL, scope: String) throws -> DutyHoursSavedHistory {
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        guard bytes.count <= archiveLimit,
              let token = Keychain.connectorToken(for: historyKey(bytes, scope: scope)) else { throw HoursError.local }
        let key = try archiveKey(token)
        let data = try AES.GCM.open(AES.GCM.SealedBox(combined: bytes), using: key,
                                    authenticating: archiveContext("history." + scope))
        let copy = try PropertyListDecoder().decode(DutyHoursSavedHistory.self, from: data)
        guard copy.id + ".hoursHistory" == url.lastPathComponent else { throw ArchiveError.invalid }
        #if !HOURS_CLOUDBASE_TRIAL
        guard copy.snapshot.useWeChat != true else { throw ArchiveError.invalid }
        #endif
        return try DutyHoursSavedHistory(archivedAt: copy.archivedAt, snapshot: copy.snapshot)
    }

    static func storeHistory(_ archive: Archive, scope: String) throws -> DutyHoursSavedHistory {
        let value = try DutyHoursSavedHistory(archivedAt: archive.date, snapshot: archive.snapshot)
        let dir = try directory(scope)
        let target = dir.appendingPathComponent(value.id + ".hoursHistory")
        guard ![".hoursHistory", ".json", ".xlsx"].contains(where: {
            FileManager.default.fileExists(atPath: dir.appendingPathComponent(value.id + $0).path)
        }) else { throw ArchiveError.duplicate }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let token = recoveryCode()
        let key = try archiveKey(token)
        guard let bytes = try AES.GCM.seal(encoder.encode(value), using: key,
                                           authenticating: archiveContext("history." + scope)).combined,
              bytes.count <= archiveLimit else { throw ArchiveError.large }
        let id = historyKey(bytes, scope: scope)
        guard Keychain.setConnectorToken(token, for: id) else { throw HoursError.local }
        let staged = dir.appendingPathComponent(randomID() + ".pending")
        do {
            try bytes.write(to: staged, options: [.atomic, .completeFileProtection])
            guard try Data(contentsOf: staged, options: .mappedIfSafe) == bytes,
                  Keychain.connectorToken(for: id) == token else { throw HoursError.local }
            // A second concurrent restore cannot replace an existing record.
            try FileManager.default.moveItem(at: staged, to: target)
            return value
        } catch {
            try? FileManager.default.removeItem(at: staged)
            Keychain.setConnectorToken("", for: id)
            throw HoursError.local
        }
    }

    static func removeHistory(_ value: DutyHoursSavedHistory, scope: String) throws {
        let file = try directory(scope, create: false).appendingPathComponent(value.id + ".hoursHistory")
        let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
        let id = historyKey(bytes, scope: scope)
        guard try readHistory(file, scope: scope).archivedAt == value.archivedAt else { throw HoursError.local }
        try FileManager.default.removeItem(at: file)
        Keychain.setConnectorToken("", for: id)
    }
}
