import SwiftUI
import UniformTypeIdentifiers

struct WuMindSpatialGuides: View {
    let framing: WuMindSpatialStaging.Framing
    var body: some View {
        if framing != .full {
            GeometryReader { proxy in
                let bounds = CGRect(origin: .zero, size: proxy.size)
                let visible = framing.cropRect(in: proxy.size)
                Path { p in
                    p.addRect(bounds)
                    p.addRect(visible)
                }
                .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                Path { p in p.addRect(visible.insetBy(dx: visible.width * 0.05, dy: visible.height * 0.05)) }
                    .stroke(.white.opacity(0.84), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

@MainActor
struct WuMindSpatialRehearsal: View {
    @ObservedObject private var store = WuMindSpatial3DStore.shared
    let camera: WuMindSceneCamera
    @State private var checking = false
    @State private var selecting = false
    @State private var result: String?
    @State private var selectedScene: UUID?
    @State private var selectedOwner: String?

    private var stage: WuMindSpatialStaging { store.scene.staging ?? .init() }
    private func setting<Value>(_ path: WritableKeyPath<WuMindSpatialStaging, Value>) -> Binding<Value> {
        Binding(get: { stage[keyPath: path] }, set: { next in
            var state = stage
            state[keyPath: path] = next
            store.updateStaging(state)
        })
    }

    var body: some View {
        DisclosureGroup("镜头预演") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("画幅", selection: setting(\.framing)) {
                    ForEach(WuMindSpatialStaging.Framing.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("主光", selection: setting(\.light)) {
                    ForEach(WuMindSpatialStaging.Light.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("人偶姿势", selection: setting(\.pose)) {
                    ForEach(WuMindSpatialStaging.Pose.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if stage.pose != .off {
                    Button("把人偶放在选中构件顶部", action: placeActor)
                        .disabled(store.selectedNode == nil)
                    Button("对准人偶", action: frameActor)
                }
                Button(action: bookmark) {
                    Label("记住当前机位与姿势", systemImage: "bookmark")
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("wumind.spatial.bookmark")
                Text("虚线是安全区，保存视角会按选定画幅裁切。预演人偶只出现在视角图片和源工程中。")
                    .font(.footnote).foregroundStyle(.secondary)
                Divider()
                Button(checking ? "正在检查模型…" : "检查本机 GLB 骨骼与材质") {
                    selectedScene = store.scene.id
                    selectedOwner = WuMindAccountScopeRegistry.shared.activeOwnerID
                    selecting = true
                }
                .disabled(checking)
                if let result {
                    Text(result).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .pickerStyle(.menu)
            .buttonStyle(.borderless)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fileImporter(isPresented: $selecting, allowedContentTypes: [UTType(filenameExtension: "glb") ?? .data]) { outcome in
            guard let url = try? outcome.get(), selectedScene == store.scene.id,
                  selectedOwner == WuMindAccountScopeRegistry.shared.activeOwnerID else { return }
            checking = true
            result = nil
            Task {
                let message = await Task.detached(priority: .userInitiated) { Self.inspect(url) }.value
                checking = false
                guard selectedScene == store.scene.id,
                      selectedOwner == WuMindAccountScopeRegistry.shared.activeOwnerID else { return }
                result = message
            }
        }
        .onChange(of: store.scene.id) { _ in result = nil; selectedOwner = nil }
    }

    private nonisolated static func inspect(_ url: URL) -> String {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            guard let count = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, count <= 64 * 1024 * 1024 else {
                throw WuMindSpatialDelivery.Failure.tooLarge
            }
            let info = try WuMindSpatialDelivery.inspect(Data(contentsOf: url, options: [.mappedIfSafe]))
            let summary = info.hasRig ? "检测到蒙皮与骨架关联" : "未确认完整的蒙皮与骨架关联"
            return "\(summary)。关节 \(info.joints) · 材质 \(info.materials) · 动作 \(info.animations) · 异常关联 \(info.missingLinks)。只核对文件结构，不上传或替换场景。"
        } catch {
            return "无法核对模型。\(error.localizedDescription)"
        }
    }

    private func placeActor() {
        guard let selected = store.selectedNode else { return }
        let p = selected.positionMM
        let top = p.y.addingReportingOverflow(selected.sizeMM.y)
        guard !top.overflow else { return }
        var updated = stage
        updated.mark = .init(x: p.x, y: top.partialValue, z: p.z)
        store.updateStaging(updated)
        store.selectedNodeID = nil
        frameActor()
    }

    private func frameActor() {
        let point = stage.mark ?? .init(x: 0, y: 0, z: 0)
        guard [point.x, point.y, point.z].allSatisfy({ (-10_000_000...10_000_000).contains($0) }) else {
            store.lastError = "人偶位置超出可用范围，请重新放置。"
            return
        }
        let distance = stage.framing == .slides ? 5300 : 3100
        let preset = WuMindSpatialCameraPreset(id: "actor", title: "人偶近景", subtitle: "预演",
            eyeMM: .init(x: point.x + 500, y: point.y + 1450, z: point.z + distance),
            targetMM: .init(x: point.x, y: point.y + 940, z: point.z), fovDeg: 48)
        camera.moveTo(preset)
    }

    private func bookmark() {
        let count = store.scene.cameraPresets.filter { $0.id.hasPrefix("saved-") }.count
        guard let value = camera.bookmark(scene: store.scene.id, revision: store.sceneRevision,
                                          owner: WuMindAccountScopeRegistry.shared.activeOwnerID,
                                          name: "机位 \(count + 1)") else {
            store.lastError = "画布正在更新，请稍后再记住机位。"
            return
        }
        store.bookmark(value)
    }
}
