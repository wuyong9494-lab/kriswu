import Combine
import Foundation

/// A department login owns the local books. No directory, response or review
/// is submitted as part of publishing a new blank form.
private actor DepartmentToolFiles {
    static let shared = DepartmentToolFiles()

    struct Book: Codable, Sendable {
        let generation: UUID
        let tools: [DepartmentTool]
    }

    private func file(_ scope: String) throws -> URL {
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
            .appendingPathComponent("DepartmentTools", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(scope + ".json")
    }

    private func snapshot(_ scope: String) throws -> Data? {
        let url = try file(scope)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 24 * 1024 * 1024 + 1),
              data.count <= 24 * 1024 * 1024 else { throw DepartmentToolError.storage }
        return data
    }

    func load(_ scope: String) throws -> Book? {
        guard let data = try snapshot(scope) else { return nil }
        let book = try JSONDecoder().decode(Book.self, from: data)
        guard Set(book.tools.map(\.id)).count == book.tools.count else { throw DepartmentToolError.storage }
        for tool in book.tools { try tool.validate() }
        return book
    }

    func save(_ scope: String, _ tools: [DepartmentTool], replacing generation: UUID?) throws -> UUID {
        // Multiple iPad scenes can edit the same local collection.
        struct Header: Decodable { let generation: UUID }
        let previous = try snapshot(scope).map { try JSONDecoder().decode(Header.self, from: $0).generation }
        guard generation == previous else { throw DepartmentToolError.stale }
        let book = Book(generation: UUID(), tools: tools)
        let data = try JSONEncoder().encode(book)
        guard data.count <= 24 * 1024 * 1024 else { throw DepartmentToolError.storage }
        try Task.checkCancellation()
        try data.write(to: file(scope), options: [.atomic, .completeFileProtection])
        return book.generation
    }

    func export(_ revision: DepartmentToolRevision, excel: Bool) throws -> URL {
        let data = try excel ? DepartmentToolExchange.excel(revision) : DepartmentToolExchange.offlinePage(revision.form)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(excel ? "部门登记汇总.xlsx" : "离线登记.html")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
}

@MainActor
final class DepartmentToolDesk: ObservableObject {
    @Published private(set) var tools: [DepartmentTool] = []
    @Published private(set) var busy = false
    @Published private(set) var ready = false
    @Published private(set) var problem: String?

    private let workspace: WeeklyPlannerWorkspace
    private let department: String
    private let login: UUID?
    private let session: Int
    private let scope: String
    private var generation: UUID?

    init(workspace: WeeklyPlannerWorkspace) {
        self.workspace = workspace
        let member = workspace.hoursDepartmentID ?? ""
        department = member
        login = workspace.app.dutyAdminLoginID
        session = workspace.weeklyPlannerSessionEpoch
        #if HOURS_CLOUDBASE_TRIAL
        let namespace = "trial"
        #else
        let namespace = "local"
        #endif
        scope = DutyHoursFiles.hash(Data((namespace + "|" + member).utf8))
    }

    var authorized: Bool {
        login != nil && workspace.app.dutyAdminLoginID == login && !department.isEmpty &&
            workspace.hoursDepartmentID == department && workspace.weeklyPlannerSessionEpoch == session
    }

    private func verify() throws {
        guard authorized, !Task.isCancelled else { throw DepartmentToolError.permission }
    }

    private func verifyMembership() async throws {
        try verify()
        guard await workspace.confirmHoursMembership() else {
            revoke()
            throw DepartmentToolError.permission
        }
        try verify()
    }

    func revoke() {
        ready = false
        tools = []
        problem = DepartmentToolError.permission.rawValue
    }

    func open() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await verifyMembership()
            let book = try await DepartmentToolFiles.shared.load(scope)
            try verify()
            tools = book?.tools ?? []
            generation = book?.generation
            ready = true
            problem = nil
        } catch {
            revoke()
            if authorized && (error as? DepartmentToolError) != .permission { problem = DepartmentToolError.storage.rawValue }
        }
    }

    func renew() async {
        guard ready, !busy else { return }
        do { try await verifyMembership() } catch { revoke() }
    }

    func tool(_ id: UUID) -> DepartmentTool? {
        guard authorized, ready else { return nil }
        return tools.first { $0.id == id }
    }

    private func transact<T: Sendable>(_ body: @MainActor () async throws -> T) async throws -> T {
        guard ready, !busy else { throw DepartmentToolError.stale }
        busy = true
        defer { busy = false }
        try await verifyMembership()
        return try await body()
    }

    private func commit(_ next: [DepartmentTool]) async throws {
        try verify()
        guard ready else { throw DepartmentToolError.permission }
        do {
            generation = try await DepartmentToolFiles.shared.save(scope, next, replacing: generation)
        } catch DepartmentToolError.stale {
            ready = false
            tools = []
            problem = "另一窗口已保存修改，请重新载入。"
            throw DepartmentToolError.stale
        } catch {
            throw DepartmentToolError.storage
        }
        try verify()
        tools = next
    }

    func create(template: DepartmentToolTemplate, form: DepartmentToolForm) async throws {
        try await transact {
            let tool = try DepartmentTool(template: template, form: form)
            try await commit([tool] + tools)
        }
    }

    func update(_ id: UUID, _ change: (inout DepartmentTool) throws -> Void) async throws {
        try await transact {
            guard let index = tools.firstIndex(where: { $0.id == id }) else { throw DepartmentToolError.stale }
            var next = tools
            try change(&next[index])
            try await commit(next)
        }
    }

    func share(_ id: UUID, revision: String, excel: Bool) async throws -> URL {
        try await transact {
            guard let item = tool(id)?.versions.first(where: { $0.id == revision }),
                  excel || item.open else { throw DepartmentToolError.expired }
            let url: URL
            do { url = try await DepartmentToolFiles.shared.export(item, excel: excel) }
            catch { throw DepartmentToolError.storage }
            guard authorized, ready, !Task.isCancelled else {
                try? FileManager.default.removeItem(at: url)
                throw DepartmentToolError.permission
            }
            return url
        }
    }

    enum Operation: String { case publish, list, close }

    func link(_ revision: DepartmentToolRevision) -> URL? {
        #if HOURS_CLOUDBASE_TRIAL
        guard authorized, ready, revision.state == .online, revision.open,
              let base = Bundle.main.object(forInfoDictionaryKey: "DutyHoursWeChatURL") as? String,
              base.hasPrefix("https://"), base.hasSuffix("/collect") else { return nil }
        return URL(string: base + "/tools/" + revision.id)
        #else
        return nil
        #endif
    }

    /// Explicit user actions only. A lost response can be retried using the same
    /// immutable version UUID. Never offer a link before server and disk agree.
    func online(_ operation: Operation, id: UUID, version: String) async throws {
        #if HOURS_CLOUDBASE_TRIAL
        try await transact {
            guard let index = tools.firstIndex(where: { $0.id == id }), let uuid = UUID(uuidString: version),
                  tools[index].current.id == version else { throw DepartmentToolError.stale }
            let item = tools[index].current
            let payload: Data
            if operation == .publish {
                guard item.state == .local, item.open else { throw DepartmentToolError.stale }
                let remaining = item.form.end.timeIntervalSinceNow
                guard remaining >= 86400, remaining <= 90 * 86400, item.form.deadline < 1_811_520_000 else {
                    throw DutyHoursConnection.Problem(errorDescription: "测试链接的有效期为 1 至 90 天，最晚至北京时间 2027 年 5 月 28 日。请新建版本调整截止时间。")
                }
                payload = try JSONEncoder().encode(item.form)
            } else {
                guard item.state == .online else { throw DepartmentToolError.stale }
                payload = try JSONEncoder().encode(["id": version])
            }
            let connection = try DutyHoursConnection(department: department, workspace: workspace)
            let reply = try await connection.departmentToolRequest(operation.rawValue, id: uuid, body: payload)
            try connection.validate()
            var next = tools
            try next[index].change(version) { revision in
                if operation == .publish {
                    struct Publication: Decodable { let id: String; let url: String }
                    revision.state = .online
                    guard let publication = try? JSONDecoder().decode(Publication.self, from: reply),
                          publication.id == version, publication.url == link(revision)?.absoluteString else {
                        throw DepartmentToolError.network
                    }
                } else {
                    guard let snapshot = try? JSONDecoder().decode(DepartmentToolRevision.Snapshot.self, from: reply)
                    else { throw DepartmentToolError.network }
                    try revision.merge(snapshot, closing: operation == .close)
                }
            }
            try await commit(next)
        }
        #else
        throw DepartmentToolError.notConfigured
        #endif
    }
}
