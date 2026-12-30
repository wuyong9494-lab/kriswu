import Foundation

/// Local, editable demonstration geometry. No live coordinates or operational ephemerides.
enum WuMindMissionPreset: String, CaseIterable, Identifiable {
    case orbit = "遥感卫星与轨道"
    case station = "地面站天线阵列"
    case crew = "舱外航天员"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .orbit: return "globe.asia.australia"
        case .station: return "antenna.radiowaves.left.and.right"
        case .crew: return "figure.stand"
        }
    }

    func scene() -> WuMindSpatialSceneDocument {
        var parts: [WuMindSpatialNode] = []
        var views: [WuMindSpatialCameraPreset] = []
        func piece(_ name: String, _ x: Int, _ y: Int, _ z: Int, _ w: Int, _ h: Int, _ d: Int,
                   _ color: String, _ shape: String? = nil, yaw: Double = 0) {
            parts.append(.init(name: name, category: .freeformProp, positionMM: .init(x: x, y: y, z: z),
                               sizeMM: .init(x: w, y: h, z: d), rotationYDeg: yaw,
                               material: .init(preset: .brushedSlate, primaryHex: color),
                               roomTag: rawValue, modelingKind: shape))
        }
        func view(_ title: String, _ x: Int, _ y: Int, _ z: Int, _ focus: Int, _ near: Int = 0) {
            views.append(.init(id: "mission-\(views.count)", title: title, subtitle: rawValue,
                               eyeMM: .init(x: x, y: y, z: z), targetMM: .init(x: 0, y: focus, z: near)))
        }
        let pearl = "#EBF2FB", gold = "#F2B85A", navy = "#112442", blue = "#2852AA", steel = "#7899BE"
        let round = "mission.ellipsoid"
        switch self {
        case .orbit:
            piece("地球示意体", 0, 1000, 0, 5000, 5000, 5000, "#226CAD", round)
            for i in 0..<64 {
                let angle = Double(i) * .pi / 32
                piece("轨迹 \(i + 1)", Int(4900 * sin(angle)), 3475, Int(4900 * cos(angle)),
                      420, 50, 50, i.isMultiple(of: 8) ? gold : "#6DD1DC", yaw: angle * 180 / .pi)
            }
            piece("卫星平台", 0, 3080, 4900, 900, 840, 850, gold)
            piece("姿态控制舱", 0, 3920, 4900, 760, 260, 720, pearl)
            piece("对地光学载荷", 0, 3150, 4350, 610, 610, 400, navy, round)
            piece("测控天线", 0, 4180, 4900, 520, 100, 520, pearl, "mission.reflector")
            for side in [-1, 1] {
                let wing = side == -1 ? "左翼" : "右翼"
                piece(wing + "展开轴", side * 1360, 3450, 4900, 1820, 100, 100, steel)
                for panel in 0..<4 {
                    let x = side * (900 + 370 * panel)
                    piece(wing + "光伏板 \(panel + 1)", x, 2990, 4900, 344, 1020, 64, blue)
                    piece(wing + "导电栅 \(panel + 1)", x, 3000, 4934, 50, 1000, 54, steel)
                }
            }
            view("轨道全景", 5800, 10900, 13400, 3200)
            view("星体近景", 2250, 5150, 9780, 3500, 4900)
            view("轨道俯视", 0, 16000, 500, 3300)
        case .station:
            piece("站区基台", 0, 0, 0, 17600, 240, 10900, navy)
            for i in -1...1 {
                let x = i * 5500, z = i == 0 ? 2250 : -950
                let prefix = "\(i + 2) 号站 · "
                piece(prefix + "基座", x, 240, z, 2900, 430, 2900, steel)
                piece(prefix + "支架", x, 670, z, 1100, 1750, 1100, pearl)
                piece(prefix + "俯仰轴", x, 2010, z, 1640, 680, 1390, gold, round)
                piece(prefix + "抛物面", x, 2600, z, 4900, 1080, 4900, pearl, "mission.reflector")
                piece(prefix + "馈源杆", x, 2600, z, 130, 1400, 130, steel)
                piece(prefix + "馈源", x, 3950, z, 410, 320, 410, gold, round)
            }
            piece("控制室", 0, 240, -3440, 4550, 2200, 2480, steel)
            piece("控制室玻璃", 0, 1090, -2180, 4170, 1050, 60, blue)
            view("站区全景", 11100, 13800, 19300, 1700)
            view("馈源近景", 4750, 5800, 7350, 2700, 2250)
            view("站区俯视", 0, 22300, 300, 0)
        case .crew:
            piece("生命保障背包", 0, 800, -255, 560, 750, 290, steel)
            piece("舱外服躯干", 0, 690, 0, 690, 880, 500, pearl, round)
            piece("控制面板", 0, 1030, 227, 300, 190, 92, navy)
            piece("状态指示", 0, 1100, 281, 190, 50, 50, gold)
            piece("头盔", 0, 1400, 0, 560, 545, 550, pearl, round)
            piece("镀金面罩", 0, 1480, 140, 497, 375, 378, gold, round)
            for side in [-1, 1] {
                let label = side == -1 ? "左" : "右"
                piece(label + "肩", side * 337, 1140, 0, 282, 340, 310, pearl, round)
                piece(label + "臂章", side * 367, 1140, 0, 224, 68, 235, "#D64C43", round)
                piece(label + "臂", side * 383, 825, 0, 215, 405, 216, pearl, round)
                piece(label + "手套", side * 387, 700, 32, 190, 227, 205, steel, round)
                piece(label + "腿", side * 149, 125, 0, 295, 785, 334, pearl, round)
                piece(label + "膝", side * 149, 331, 128, 228, 198, 107, steel, round)
                piece(label + "靴", side * 149, 0, 65, 261, 232, 411, navy)
            }
            view("正面", 0, 1090, 3030, 980)
            view("装备", 2010, 1800, 2500, 1140)
            view("背包", -1300, 1480, -2680, 980)
        }
        return .init(title: rawValue, sceneType: .modernPavilion, creationMode: .textDescription,
                     sourcePrompt: rawValue, isConceptScene: true,
                     disclaimerBanner: "教学示意模型，尺寸与位置为演示数据。", weather: .nightSciFi,
                     nodes: parts, cameraPresets: views)
    }
}

/// Shared surface of revolution, based at y = 0, in metres. SceneKit and GLB use identical topology.
struct WuMindMissionSurface {
    var positions: [Float] = []
    var normals: [Float] = []
    var indices: [UInt16] = []

    init?(_ node: WuMindSpatialNode) {
        let dish = node.modelingKind == "mission.reflector"
        guard dish || node.modelingKind == "mission.ellipsoid" else { return nil }
        let a = node.sizeMM.xMeters / 2, h = node.sizeMM.yMeters, b = node.sizeMM.zMeters / 2
        guard a > 0, b > 0, h > 0 else { return nil }
        let rings = 16, segments = 32
        for i in 0...rings {
            let t = Float(i) / Float(rings)
            let angle = (t - 0.5) * Float.pi
            let r = dish ? (1 - t) : max(0, cos(angle))
            let y = dish ? r * r : (1 + sin(angle)) / 2
            let radial = dish ? -2 * r : r
            let ny = (dish ? 1 : 2 * sin(angle)) / h
            for j in 0..<segments {
                let theta = Float(j) * 2 * Float.pi / Float(segments)
                let x = cos(theta), z = sin(theta)
                let nx = radial * x / a, nz = radial * z / b
                let length = sqrt(nx * nx + ny * ny + nz * nz)
                positions += [a * x * r, h * y, b * z * r]
                normals += [nx / length, ny / length, nz / length]
                if i < rings {
                    let m = UInt16(i * segments + j)
                    let n = UInt16(i * segments + (j + 1) % segments)
                    let k = UInt16(segments)
                    if dish || i > 0 { indices += [m, m + k, n] }
                    if i < rings - 1 { indices += [n, m + k, n + k] }
                }
            }
        }
        if dish {
            let offset = UInt16(positions.count / 3)
            positions += positions
            normals += normals.map { -$0 }
            indices += indices.reversed().map { $0 + offset }
        }
    }
}
