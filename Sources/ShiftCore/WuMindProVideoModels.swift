import Foundation

// MARK: - Cross-Project Character Asset Vault (3-View Face Lock + Voice)

public struct WuMindCharacterAsset: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var roleSummary: String
    public var wardrobeNotes: String
    public var appearancePrompt: String
    public var voicePreset: WuMindDramaVoicePreset
    public var frontPortraitBase64: String?
    public var sidePortraitBase64: String?
    public var fullBodyPortraitBase64: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        roleSummary: String = "",
        wardrobeNotes: String = "",
        appearancePrompt: String = "",
        voicePreset: WuMindDramaVoicePreset = .warmFemale,
        frontPortraitBase64: String? = nil,
        sidePortraitBase64: String? = nil,
        fullBodyPortraitBase64: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.roleSummary = roleSummary
        self.wardrobeNotes = wardrobeNotes
        self.appearancePrompt = appearancePrompt
        self.voicePreset = voicePreset
        self.frontPortraitBase64 = frontPortraitBase64
        self.sidePortraitBase64 = sidePortraitBase64
        self.fullBodyPortraitBase64 = fullBodyPortraitBase64
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var primaryPortraitBase64: String? {
        [frontPortraitBase64, sidePortraitBase64, fullBodyPortraitBase64]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
    }

    public var allReferenceImagesBase64: [String] {
        [frontPortraitBase64, sidePortraitBase64, fullBodyPortraitBase64]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public var turnaroundCount: Int {
        allReferenceImagesBase64.count
    }

    public func toDramaCharacter() -> WuMindDramaCharacter {
        let fullAppearance = [appearancePrompt, wardrobeNotes.isEmpty ? nil : "服装造型：\(wardrobeNotes)"]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "；")
        return WuMindDramaCharacter(
            id: UUID(),
            name: name,
            roleSummary: roleSummary,
            appearanceTag: fullAppearance.isEmpty ? name : fullAppearance,
            voicePreset: voicePreset,
            referenceImageBase64: primaryPortraitBase64
        )
    }

    public static func from(_ character: WuMindDramaCharacter) -> WuMindCharacterAsset {
        WuMindCharacterAsset(
            id: UUID(),
            name: character.name,
            roleSummary: character.roleSummary,
            wardrobeNotes: "",
            appearancePrompt: character.appearanceTag,
            voicePreset: character.voicePreset,
            frontPortraitBase64: character.referenceImageBase64
        )
    }
}

// MARK: - 6-Axis Cinema Camera Control (Kling Official Native + Universal Fallback)

public struct WuMindCameraControl6Axis: Codable, Equatable, Hashable, Sendable {
    public var horizontal: Double
    public var vertical: Double
    public var pan: Double
    public var tilt: Double
    public var roll: Double
    public var zoom: Double

    public init(
        horizontal: Double = 0,
        vertical: Double = 0,
        pan: Double = 0,
        tilt: Double = 0,
        roll: Double = 0,
        zoom: Double = 0
    ) {
        self.horizontal = Self.clamp(horizontal)
        self.vertical = Self.clamp(vertical)
        self.pan = Self.clamp(pan)
        self.tilt = Self.clamp(tilt)
        self.roll = Self.clamp(roll)
        self.zoom = Self.clamp(zoom)
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        let clamped = max(-10.0, min(10.0, value))
        return (clamped * 10).rounded() / 10
    }

    public var isNeutral: Bool {
        abs(horizontal) < 0.05 &&
            abs(vertical) < 0.05 &&
            abs(pan) < 0.05 &&
            abs(tilt) < 0.05 &&
            abs(roll) < 0.05 &&
            abs(zoom) < 0.05
    }

    public func toGatewayDict() -> [String: Double] {
        [
            "horizontal": Self.clamp(horizontal),
            "vertical": Self.clamp(vertical),
            "pan": Self.clamp(pan),
            "tilt": Self.clamp(tilt),
            "roll": Self.clamp(roll),
            "zoom": Self.clamp(zoom),
        ]
    }

    public var promptFallbackDirective: String? {
        var parts: [String] = []
        if horizontal > 0.05 { parts.append("向右平移(\(Self.fmt(horizontal)))") }
        else if horizontal < -0.05 { parts.append("向左平移(\(Self.fmt(abs(horizontal))))") }
        if vertical > 0.05 { parts.append("向上升镜(\(Self.fmt(vertical)))") }
        else if vertical < -0.05 { parts.append("向下降镜(\(Self.fmt(abs(vertical))))") }
        if zoom > 0.05 { parts.append("向前推进(\(Self.fmt(zoom)))") }
        else if zoom < -0.05 { parts.append("向后拉远(\(Self.fmt(abs(zoom))))") }
        if pan > 0.05 { parts.append("向右摇镜(\(Self.fmt(pan)))") }
        else if pan < -0.05 { parts.append("向左摇镜(\(Self.fmt(abs(pan))))") }
        if tilt > 0.05 { parts.append("向上仰拍(\(Self.fmt(tilt)))") }
        else if tilt < -0.05 { parts.append("向下俯拍(\(Self.fmt(abs(tilt))))") }
        if roll > 0.05 { parts.append("顺时针倾斜(\(Self.fmt(roll)))") }
        else if roll < -0.05 { parts.append("逆时针倾斜(\(Self.fmt(abs(roll))))") }
        guard !parts.isEmpty else { return nil }
        return "6轴运镜：" + parts.joined(separator: "、")
    }

    private static func fmt(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }

    public static let neutral = WuMindCameraControl6Axis()
    public static let dollyIn = WuMindCameraControl6Axis(zoom: 5)
    public static let dollyOut = WuMindCameraControl6Axis(zoom: -5)
    public static let orbitLeft = WuMindCameraControl6Axis(horizontal: -4, pan: 3)
    public static let orbitRight = WuMindCameraControl6Axis(horizontal: 4, pan: -3)
    public static let craneUp = WuMindCameraControl6Axis(vertical: 5, tilt: -2)
    public static let dutchTilt = WuMindCameraControl6Axis(roll: 4, zoom: 2)
    public static let hitchcockZoom = WuMindCameraControl6Axis(vertical: 1, zoom: -6)

    public static let cinemaPresets: [(title: String, icon: String, control: WuMindCameraControl6Axis)] = [
        ("重置", "arrow.counterclockwise", .neutral),
        ("缓慢推近", "plus.magnifyingglass", .dollyIn),
        ("平稳拉远", "minus.magnifyingglass", .dollyOut),
        ("左环绕", "arrow.triangle.2.circlepath", .orbitLeft),
        ("右环绕", "arrow.2.circlepath", .orbitRight),
        ("航拍升镜", "arrow.up.right.and.arrow.down.left", .craneUp),
        ("希区柯克", "camera.metering.spot", .hitchcockZoom),
        ("荷兰斜角", "rotate.right", .dutchTilt),
    ]
}

// MARK: - Touch Motion Brush (Kling Official dynamic_masks + Universal Spatial Translation)

public struct WuMindBrushPoint: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = max(0, min(1, x.isFinite ? x : 0))
        self.y = max(0, min(1, y.isFinite ? y : 0))
    }
}

public struct WuMindMotionBrushStroke: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var points: [WuMindBrushPoint]

    public init(id: UUID = UUID(), points: [WuMindBrushPoint]) {
        self.id = id
        self.points = points
    }
}

public struct WuMindNormalizedRect: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(id: UUID = UUID(), x: Double, y: Double, width: Double, height: Double) {
        self.id = id
        self.x = max(0, min(1, x))
        self.y = max(0, min(1, y))
        self.width = max(0, min(1, width))
        self.height = max(0, min(1, height))
    }
}

public struct WuMindMotionBrushPayload: Codable, Equatable, Hashable, Sendable {
    public var strokes: [WuMindMotionBrushStroke]
    public var staticRegionBoxes: [WuMindNormalizedRect]

    public init(
        strokes: [WuMindMotionBrushStroke] = [],
        staticRegionBoxes: [WuMindNormalizedRect] = []
    ) {
        self.strokes = strokes
        self.staticRegionBoxes = staticRegionBoxes
    }

    public var isEmpty: Bool {
        strokes.filter { $0.points.count >= 2 }.isEmpty && staticRegionBoxes.isEmpty
    }

    public var strokeCount: Int {
        strokes.filter { $0.points.count >= 2 }.count
    }

    public var promptFallbackDirective: String? {
        var hints: [String] = []
        for (idx, stroke) in strokes.prefix(4).enumerated() where stroke.points.count >= 2 {
            let p0 = stroke.points[0]
            let p1 = stroke.points[stroke.points.count - 1]
            let dx = p1.x - p0.x
            let dy = p1.y - p0.y
            let h = abs(dx) > 0.08 ? (dx > 0 ? "向右" : "向左") : ""
            let v = abs(dy) > 0.08 ? (dy > 0 ? "向下" : "向上") : ""
            let dir = (h + v).isEmpty ? "轻微局部律动" : (h + v)
            hints.append("轨迹\(idx + 1)从(\(Int((p0.x * 100).rounded()))%,\(Int((p0.y * 100).rounded()))%)\(dir)平滑移动")
        }
        if !staticRegionBoxes.isEmpty {
            hints.append("保持\(staticRegionBoxes.count)处静止区域锁定不动")
        }
        guard !hints.isEmpty else { return nil }
        return "运动轨迹：" + hints.joined(separator: "；")
    }

    public func toGatewayDict() -> [String: Any] {
        [
            "strokes": strokes.prefix(6).compactMap { stroke -> [String: Any]? in
                guard stroke.points.count >= 2 else { return nil }
                return [
                    "points": stroke.points.prefix(77).map { ["x": $0.x, "y": $0.y] },
                ]
            },
            "staticRegionBoxes": staticRegionBoxes.prefix(6).map { rect in
                ["x": rect.x, "y": rect.y, "width": rect.width, "height": rect.height]
            },
        ]
    }
}

// MARK: - Gateway Official Direct Channels Capability Status

public struct WuMindOfficialChannelStatus: Codable, Equatable, Sendable {
    public struct Channels: Codable, Equatable, Sendable {
        public var klingDirect: Bool
        public var volcengineArkDirect: Bool
        public var volcengineVisualDirect: Bool?
        public var aihubmix: Bool

        public init(
            klingDirect: Bool = false,
            volcengineArkDirect: Bool = false,
            volcengineVisualDirect: Bool? = false,
            aihubmix: Bool = false
        ) {
            self.klingDirect = klingDirect
            self.volcengineArkDirect = volcengineArkDirect
            self.volcengineVisualDirect = volcengineVisualDirect
            self.aihubmix = aihubmix
        }
    }

    public struct ProFeatures: Codable, Equatable, Sendable {
        public var lipSync: Bool
        public var nativeVideoExtend: Bool
        public var lastFrameExtendFallback: Bool
        public var motionBrush: Bool
        public var cameraControl6Axis: Bool
        public var arkLastFrameChain: Bool

        public init(
            lipSync: Bool = false,
            nativeVideoExtend: Bool = false,
            lastFrameExtendFallback: Bool = true,
            motionBrush: Bool = false,
            cameraControl6Axis: Bool = false,
            arkLastFrameChain: Bool = false
        ) {
            self.lipSync = lipSync
            self.nativeVideoExtend = nativeVideoExtend
            self.lastFrameExtendFallback = lastFrameExtendFallback
            self.motionBrush = motionBrush
            self.cameraControl6Axis = cameraControl6Axis
            self.arkLastFrameChain = arkLastFrameChain
        }
    }

    public var officialChannels: Channels
    public var supportedProFeatures: ProFeatures

    public init(
        officialChannels: Channels = .init(),
        supportedProFeatures: ProFeatures = .init()
    ) {
        self.officialChannels = officialChannels
        self.supportedProFeatures = supportedProFeatures
    }

    public var hasAnyOfficialDirect: Bool {
        officialChannels.klingDirect
            || officialChannels.volcengineArkDirect
            || (officialChannels.volcengineVisualDirect == true)
    }
}
