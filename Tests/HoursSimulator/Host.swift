#if HOURS_HARNESS && targetEnvironment(simulator)
import SwiftUI
import UIKit

// The host deliberately has no accounts, Worker client, signing, or production storage.
// Compile the actual task screen and system ActivityView against one offline response.
typealias Item = DutyHoursCollection
let arguments = ProcessInfo.processInfo.arguments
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
    func update(_ item: Item, action: String, ref: String? = nil, extensionDate: Date? = nil,
                rollover: DutyHoursRollover? = nil) async throws -> Item {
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
    static func readOriginal(_ t:Item, scope:String) throws -> DutyHoursWorkbook { try SampleRoster.template() }
    static func export(_ t:Item, scope:String, kind:Item.ExportKind) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = dir.appendingPathComponent(t.deliveryName)
        let data = try t.exportWorkbook(SampleRoster.template(), kind: kind)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: file)
        return file
    }
    static func load(_ scope:String) throws -> (items: [Item], unavailable: Int) {
        ([try SampleRoster.task(sample: arguments.contains("--sample"), closed: arguments.contains("--closed"))], 0)
    }
}

@main struct SimulatorHost: App {
    @StateObject private var notice = ToastCenter.shared
    var body: some Scene {
        WindowGroup {
            if arguments.contains("--sample"),
               let item = try? DutyHoursFiles.load("sandbox").items[0],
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
            .preferredColorScheme(arguments.contains("--dark") ? .dark : arguments.contains("--light") ? .light : nil)
            }
        }
    }
}
#endif

#if HOURS_HARNESS && targetEnvironment(simulator)
/// Observe UIKit presenting the real controller. Do not query every child of
/// the system share extension from XCTest or force any activity to run.
@MainActor
enum PresentedActivity {
    static func observe(_ controller: UIActivityViewController, items: [Any]) {
        guard let nonce = ProcessInfo.processInfo.environment["HOURS_SHARE_CHECK"],
              items.count == 1, let payload = items.first as? SharePayload else { return }
        let actual: String
        if let text = payload.item as? String {
            let address = server + "/hours/" + DutyHoursFiles.id + "#" + Keychain.fragment
            guard text.components(separatedBy: "\n").last == address, text.contains("工时填报"),
                  !text.contains("示例部门"), !text.contains("示例成员") else { return }
            actual = "text"
        } else if let image = payload.item as? UIImage,
                  let cg = image.cgImage, cg.width >= 900, cg.height >= 1100 {
            actual = "card"
        } else { return }
        Task { @MainActor [weak controller] in
            for _ in 0..<110 {
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard let controller else { return }
                guard let view = controller.viewIfLoaded,
                      let window = view.window, !window.isHidden, !view.isHidden, view.alpha > 0.9,
                      window.windowScene?.activationState == .foregroundActive,
                      !controller.isBeingDismissed, !controller.isBeingPresented,
                      controller.transitionCoordinator == nil else { continue }
                let visible = window.bounds.intersection(view.convert(view.bounds, to: window))
                guard visible.width > 150, visible.height > 120 else { continue }
                // The ephemeral name encodes only the activity type. No data
                // from the payload, URL or employee records leaves the app.
                let name = CFNotificationName(rawValue: "\(nonce).\(actual)" as CFString)
                CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), name, nil, nil, true)
                return
            }
        }
    }
}
#endif
