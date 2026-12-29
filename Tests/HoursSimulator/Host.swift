#if HOURS_HARNESS && targetEnvironment(simulator)
import SwiftUI
import UIKit

// The host deliberately has no accounts, Worker client, signing, or production storage.
// Compile the actual task screen and system ActivityView against one offline response.
typealias Item = DutyHoursCollection
private let arguments = ProcessInfo.processInfo.arguments
private let server = "https://mobile-example-employee-operations-0123456789.example.invalid"
enum DS { enum Palette { static let accent = Color.indigo } }
enum AppStore { static var isDemo: Bool { false } }
struct AppAccountManager { static let shared = Self(); let isExternalRestricted = false }
enum WuMindGatewayConfiguration { static func bundledAddress() -> String? { server } }
struct WuMindStore {
    static let shared = Self()
    let gatewayBaseURL = server
    let managedAccountID = "local"
    func ensureManagedAccount(displayName: String) async throws {}
}
enum Keychain {
    static let fragment = String(repeating: "0123456789abcdef", count: 4)
    static func connectorToken(for id: String) -> String? {
        arguments.contains("--missing") ? nil : fragment
    }
}
@MainActor final class ToastCenter: ObservableObject {
    enum Style { case success }
    static let shared = ToastCenter()
    @Published var copied = false
    func show(_ message: String, style: Style) {
        copied = UIPasteboard.general.string == server + "/hours/" + DutyHoursFiles.id + "#" + Keychain.fragment
    }
}
struct DutyHoursImport {
    let workbook: DutyHoursWorkbook
    let digest: String
    let name: String
    let people: Int
    init(url: URL) throws { throw Item.Failure.badFile }
}
struct DutyHoursConnection {
    let origin = server
    let scope = "sandbox"
    init(department: String) throws {}
    func validate() throws {}
    func update(_ item: Item, action: String, ref: String? = nil, extensionDate: Date? = nil) async throws -> Item {
        guard action == "status" else { throw Item.Failure.network }
        var result = item
        if let status = item.status { try result.receive(status) }
        return result
    }
}
enum DutyHoursFiles {
    static let id = String(repeating:"0", count:32)
    static func keyID(_ scope:String, _ id:String) -> String { id }
    static func remove(_ t:Item, scope:String) throws { throw Item.Failure.local }
    static func save(_ t:Item, scope:String) throws {}
    static func prepare(_ source:DutyHoursImport, deadline:Date, scope:String) throws -> Item { throw Item.Failure.local }
    static func readOriginal(_ t:Item, scope:String) throws -> DutyHoursWorkbook { throw Item.Failure.local }
    static func export(_ t:Item, scope:String, kind:Item.ExportKind) throws -> URL { throw Item.Failure.local }
    static func load(_ scope:String) throws -> [Item] {
        let deadline = arguments.contains("--sample") ? 1799110860 : Int(Date().timeIntervalSince1970) + 86400
        let months = [DutyHoursWorkbook.Month(key:"2026-11",days:21),.init(key:"2026-12",days:23)]
        let invitation = Item.Invitation(id:id,months:months,deadline:deadline,members:[])
        let roster = (1...39).map { Item.Participant(id:String($0),name:"示例成员\($0)",employeeID:String(format:"%04d",$0),rows:[$0+3]) }
        var task = Item(invitation:invitation,participants:roster,created:Date(),digest:"demo",originalName:"示例部门.xlsx")
        let rows: [Item.Submission] = roster.enumerated().map { i, p in
            Item.Submission(ref:p.id,version:1,submittedAt:i==0 ? 1 : 0,returned:false,values:i==0 ? [[21,23]] : nil)
        }
        try task.receive(.init(id:id,deadline:deadline,closed:arguments.contains("--closed"),members:rows))
        return [task]
    }
}

@main struct SimulatorHost: App {
    @StateObject private var notice = ToastCenter.shared
    var body: some Scene {
        WindowGroup {
            if arguments.contains("--sample"),
               let item = try? DutyHoursFiles.load("sandbox")[0],
               let picture = DutyHoursInvitationCard.render(item, address: server + "/hours/" + DutyHoursFiles.id + "#" + Keychain.fragment) {
                Image(uiImage: picture).resizable().aspectRatio(contentMode: .fit).accessibilityLabel("模拟邀请卡").accessibilityIdentifier("local.poster")
            } else {
            VStack(spacing: 0) {
                Text(notice.copied ? "已核对复制" : "部门周工作台").font(.headline).frame(height:44)
                Text("工时填报").frame(height:38)
                DutyHoursView(department:"fixture")
            }
            .frame(maxWidth: arguments.contains("--narrow") ? 320 : .infinity)
            .environment(\.dynamicTypeSize, arguments.contains("--large") ? .accessibility1 : .large)
            .preferredColorScheme(arguments.contains("--dark") ? .dark : .light)
            }
        }
    }
}
#endif
