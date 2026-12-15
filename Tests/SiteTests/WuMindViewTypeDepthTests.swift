import SwiftUI
import UIKit
import XCTest
@testable import ShiftReminder

/// Regression guard for TestFlight crash `ALVG3SdrqvNYVYc5EtzNSG0` (`1.2 (723)`):
/// On real iPhone hardware (1 MB main-thread stack vs 8 MB on iOS Simulator),
/// a monolithic SwiftUI `View.Body` with dozens of chained modifiers and inlined
/// computed `some View` helpers overflows the stack inside `libswiftCore`'s
/// `swift_getTypeByMangledName` -> `TypeDecoder::decodeMangledType`.
///
/// Checking both generic nesting depth (`String(reflecting:)`) and mangled type
/// byte length (`_mangledTypeName`) directly verifies that the root and WuMind
/// views preserve shallow nominal type boundaries.
@MainActor
final class WuMindViewTypeDepthTests: XCTestCase {
    private static func maxGenericDepth(of type: Any.Type) -> Int {
        let reflected = String(reflecting: type)
        var depth = 0
        var best = 0
        for ch in reflected {
            if ch == "<" {
                depth += 1
                if depth > best { best = depth }
            } else if ch == ">" {
                depth = max(0, depth - 1)
            }
        }
        return best
    }

    private func assertShallowBody<V: View>(
        _ viewType: V.Type,
        maxDepth: Int,
        maxMangledBytes: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let depth = Self.maxGenericDepth(of: V.Body.self)
        let mangledBytes = _mangledTypeName(V.Body.self)?.utf8.count ?? 0
        print("[ViewTypeDepth] \(V.self).Body depth=\(depth) mangledBytes=\(mangledBytes)")
        XCTAssertLessThanOrEqual(
            depth,
            maxDepth,
            "\(V.self).Body generic nesting depth \(depth) exceeds safe real-device limit \(maxDepth)",
            file: file,
            line: line
        )
        XCTAssertGreaterThan(mangledBytes, 0, file: file, line: line)
        XCTAssertLessThanOrEqual(
            mangledBytes,
            maxMangledBytes,
            "\(V.self).Body mangled type length \(mangledBytes) exceeds safe real-device limit \(maxMangledBytes)",
            file: file,
            line: line
        )
    }

    func testFlagshipViewBodiesStayWithinRealDeviceStackBudget() {
        assertShallowBody(RootView.self, maxDepth: 16, maxMangledBytes: 2_500)
        assertShallowBody(WuMindWorkspaceView.self, maxDepth: 16, maxMangledBytes: 2_500)
        assertShallowBody(WuMindWorkspacePresentationHost.self, maxDepth: 16, maxMangledBytes: 2_500)
        assertShallowBody(WuMindWorkspaceNavigationRoot.self, maxDepth: 20, maxMangledBytes: 4_000)
        assertShallowBody(WuMindTurnView.self, maxDepth: 16, maxMangledBytes: 2_500)
        assertShallowBody(WorkspaceLauncherHomeView.self, maxDepth: 36, maxMangledBytes: 10_000)
        assertShallowBody(WuMindWorkbenchView.self, maxDepth: 36, maxMangledBytes: 10_000)
        assertShallowBody(WuMindWorksView.self, maxDepth: 36, maxMangledBytes: 10_000)
        #if BLADERIFT_STANDALONE
        assertShallowBody(DuelHomeView.self, maxDepth: 36, maxMangledBytes: 10_000)
        #endif
    }

    func testWuMindWorkspaceAndLauncherLayoutCleanlyAtZeroAndPhoneSizes() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }

        // Verify portrait launcher card width guard when GeometryReader reports zero size.
        let launcherHost = UIHostingController(
            rootView: WorkspaceLauncherHomeView(onSelectDuty: {}, onSelectWuMind: {}, onSelectGames: {})
                .environmentObject(AppStore.shared)
        )
        window.rootViewController = launcherHost
        window.makeKeyAndVisible()
        launcherHost.view.frame = .zero
        launcherHost.view.setNeedsLayout()
        launcherHost.view.layoutIfNeeded()
        launcherHost.view.frame = window.bounds
        launcherHost.view.setNeedsLayout()
        launcherHost.view.layoutIfNeeded()

        // Verify WuMindWorkspaceView mounts and lays out cleanly on iPhone viewport.
        let wumindHost = UIHostingController(
            rootView: WuMindWorkspaceView(onClose: nil, onReturnHome: {})
                .environmentObject(AppStore.shared)
        )
        window.rootViewController = wumindHost
        wumindHost.view.frame = window.bounds
        wumindHost.view.setNeedsLayout()
        wumindHost.view.layoutIfNeeded()
        XCTAssertEqual(wumindHost.view.bounds.width, 402, accuracy: 0.5)
        XCTAssertEqual(wumindHost.view.bounds.height, 874, accuracy: 0.5)

        // Verify WuMindTurnView mounts cleanly with reasoning + answer.
        let sampleTurn = WuMindTurn(
            question: "验证实机栈深度回归测试",
            reasoning: "分步拆分为具名 SwiftUI 子视图以降低泛型元数据解码深度。",
            reasoningSeconds: 2,
            answer: "已完成 WuMind 工作区与消息卡片的具名拆分。",
            modelLabel: "WuMind Test",
            provider: .deepSeek,
            isDeepThinking: true,
            state: .complete
        )
        let turnHost = UIHostingController(
            rootView: WuMindTurnView(
                turn: sampleTurn,
                isLast: true,
                isGenerating: false,
                thinkingStartedAt: nil,
                elevatedSurface: DS.Palette.cardSurface,
                subtleBorder: DS.Palette.hairline,
                onCopy: { _ in },
                onRetryPrompt: { _ in },
                onRegenerate: {},
                onManageKey: {},
                onOpenWallet: {}
            )
        )
        window.rootViewController = turnHost
        turnHost.view.frame = window.bounds
        turnHost.view.setNeedsLayout()
        turnHost.view.layoutIfNeeded()
        XCTAssertGreaterThan(turnHost.view.bounds.height, 0)
    }
}
