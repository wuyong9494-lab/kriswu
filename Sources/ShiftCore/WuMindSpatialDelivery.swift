import Foundation

/// Optional extension to the existing v1 project. Bookmarks keep their own staging
/// so a later lighting/pose change cannot alter an earlier composition.
public struct WuMindSpatialStaging: Codable, Equatable, Sendable {
    public enum Framing: String, Codable, CaseIterable, Sendable {
        case full, slides, vertical
        public var title: String { switch self { case .full: return "全幅"; case .slides: return "横屏 16∶9"; case .vertical: return "竖屏 9∶16" } }
        public var ratio: Double? { switch self { case .full: return nil; case .slides: return 16.0 / 9; case .vertical: return 9.0 / 16 } }
    }
    public enum Light: String, Codable, CaseIterable, Sendable {
        case studio, side, rim
        public var title: String { switch self { case .studio: return "柔光"; case .side: return "侧光"; case .rim: return "逆光" } }
    }
    public enum Pose: String, Codable, CaseIterable, Sendable {
        case off, stand, point, stride
        public var title: String { switch self { case .off: return "隐藏"; case .stand: return "站立"; case .point: return "指引"; case .stride: return "迈步" } }
    }
    public var framing: Framing = .full
    public var light: Light = .studio
    public var pose: Pose = .off
    public var mark: WuMindVec3MM?
    public init() {}
}

public enum WuMindSpatialDelivery {
    public enum Failure: LocalizedError {
        case tooLarge, invalid, external
        public var errorDescription: String? {
            switch self {
            case .tooLarge: return "工程包过大，可分别保存单项文件。"
            case .invalid: return "请核对模型、预览和工程文件后重新导出。"
            case .external: return "模型引用外部文件，请先将贴图和几何数据嵌入 GLB。"
            }
        }
    }

    /// Metadata-only local inspection. Never resolves an image/buffer URI.
    public struct GLBInspection: Equatable, Sendable {
        public let materials: Int
        public let joints: Int
        public let skinnedMeshes: Int
        public let animations: Int
        public let weightedPrimitives: Int
        public let missingLinks: Int
        public var hasRig: Bool { joints > 0 && skinnedMeshes > 0 && weightedPrimitives > 0 && missingLinks == 0 }
    }

    public static func inspect(_ data: Data) throws -> GLBInspection {
        guard data.count <= 64 * 1024 * 1024 else { throw Failure.tooLarge }
        let report = try WuMindSpatialGLBExporter.validateGLB(data)
        let bytes = data.dropFirst(12).prefix(4)
        let count = bytes.reversed().reduce(0) { $0 * 256 + Int($1) }
        guard count <= 8 * 1024 * 1024, count <= data.count - 20,
              let doc = try JSONSerialization.jsonObject(with: Data(data.dropFirst(20).prefix(count))) as? [String: Any],
              let nodes = doc["nodes"] as? [[String: Any]],
              let meshes = doc["meshes"] as? [[String: Any]] else { throw Failure.invalid }
        for key in ["buffers", "images"] {
            for part in doc[key] as? [[String: Any]] ?? [] {
                if let uri = part["uri"] as? String, !uri.hasPrefix("data:") { throw Failure.external }
            }
        }
        let skins = doc["skins"] as? [[String: Any]] ?? []
        let accessors = doc["accessors"] as? [[String: Any]] ?? []
        var joints = Set<Int>(), linked = Set<Int>(), missing = 0, weighted = 0
        for skin in skins {
            guard let ids = skin["joints"] as? [Int], !ids.isEmpty else { missing += 1; continue }
            for id in ids {
                if nodes.indices.contains(id) { joints.insert(id) } else { missing += 1 }
            }
        }
        for node in nodes where node["skin"] != nil {
            guard let skin = node["skin"] as? Int, skins.indices.contains(skin),
                  let mesh = node["mesh"] as? Int, meshes.indices.contains(mesh) else { missing += 1; continue }
            linked.insert(mesh)
        }
        for id in linked {
            guard let parts = meshes[id]["primitives"] as? [[String: Any]], !parts.isEmpty else { missing += 1; continue }
            for part in parts {
                guard let attrs = part["attributes"] as? [String: Int],
                      let jointID = attrs["JOINTS_0"], let weightID = attrs["WEIGHTS_0"],
                      accessors.indices.contains(jointID), accessors.indices.contains(weightID),
                      let n = accessors[jointID]["count"] as? Int, n > 0,
                      accessors[weightID]["count"] as? Int == n else { missing += 1; continue }
                weighted += 1
            }
        }
        return .init(materials: report.materialCount, joints: joints.count, skinnedMeshes: linked.count,
                     animations: (doc["animations"] as? [Any])?.count ?? 0,
                     weightedPrimitives: weighted, missingLinks: missing)
    }

    /// This writer receives only internally generated paths and a fixed count of
    /// bounded entries. Neither the scene title nor imported paths become filenames.
    public static func archive(scene: WuMindSpatialSceneDocument, source: Data, geometry: Data,
                               plan: Data, preview: Data?, presetID: String?) throws -> Data {
        let total = source.count + geometry.count + plan.count + (preview?.count ?? 0)
        guard total <= 80 * 1024 * 1024 else { throw Failure.tooLarge }
        let report = try WuMindSpatialGLBExporter.validateGLB(geometry)
        guard report.nodeCount == scene.nodes.filter(\.isVisible).count,
              report.meshCount > 0, plan.starts(with: "%PDF-".utf8),
              try WuMindSpatial3DEngine.decodeProjectJSON(source).id == scene.id else { throw Failure.invalid }
        _ = try inspect(geometry)
        let godot = """
        config_version=5

        [application]
        config/name="Yong Spatial"
        run/main_scene="res://Scene.tscn"

        [rendering]
        renderer/rendering_method="gl_compatibility"
        """
        let tscn = WuMindSpatial3DEngine.exportGodotSceneTSCN(scene: scene, glbFilename: "Scene.glb", presetID: presetID)
        let readme = """
        在 Godot 4 导入解压后的 project.godot，等待 Scene.glb 导入完成后打开 Scene.tscn。
        原生编辑请在空间工坊导入 Scene.wumind3d.json。原始模型由该工程在本机生成，未附加任何外部参考素材。
        Plan.pdf 为平面图。预演人偶、画框及光照为本机镜头辅助，未烘焙到模型中。
        \(scene.isConceptScene ? "模拟场景，请勿用于施工测量。" : "请按工程内的尺寸标记核对。")
        """
        var files: [(String, Data)] = [
            ("project.godot",Data(godot.utf8)), ("Scene.glb",geometry), ("Scene.tscn",Data(tscn.utf8)),
            ("Scene.wumind3d.json",source), ("Plan.pdf",plan), ("README.txt",Data(readme.utf8))
        ]
        if let preview {
            guard preview.starts(with: [0xff,0xd8]) else { throw Failure.invalid }
            files.append(("Preview.jpg",preview))
        }
        return WuMindPPTXExporter.storedZIP(files)
    }
}
