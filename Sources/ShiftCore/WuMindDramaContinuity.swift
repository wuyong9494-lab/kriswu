import Foundation

/// A local reference to the selected character revisions and production notes.
/// Source images are deliberately not duplicated into every shot.
public struct WuMindDramaContinuity: Codable, Equatable, Sendable {
    public struct Cast: Codable, Equatable, Sendable {
        public let id: UUID
        public let name: String
        public let appearance: String
        public let wardrobe: String
        public let revision: Int
        public let hasPortrait: Bool
    }
    public let cast: [Cast]
    public let sceneID: UUID?
    public let group: String
    public let setting: String
    public let layout: String
    public let palette: String
    public let props: String

    public init(shot: WuMindDramaShot, project: WuMindShortDramaProject) {
        cast = WuMindShortDramaEngine.appearingCharacters(in: shot, project: project).map { actor in
            Cast(id: actor.id, name: actor.name, appearance: actor.appearanceTag, wardrobe: actor.wardrobeTag,
                 revision: actor.portraitRevision, hasPortrait: actor.referenceImageBase64?.isEmpty == false)
        }
        let scene = project.sceneAsset(for: shot)
        sceneID = scene?.id
        group = WuMindShortDramaEngine.normalizedSceneGroup(for: shot)
        setting = shot.sceneSetting
        layout = scene?.layoutDescription ?? ""
        palette = scene?.lightingAndPalette ?? ""
        props = scene?.keyProps ?? ""
    }

    public func changes(from prior: Self) -> [String] {
        var changes: [String] = []
        if cast != prior.cast { changes.append("角色或服装") }
        if group != prior.group || sceneID != prior.sceneID || setting != prior.setting ||
            layout != prior.layout || palette != prior.palette { changes.append("场景或灯光") }
        if props != prior.props { changes.append("道具") }
        return changes
    }
}

extension WuMindDramaShot {
    public func continuityIssue(in project: WuMindShortDramaProject) -> String? {
        guard let continuity else { return nil }
        let updates = WuMindDramaContinuity(shot: self, project: project).changes(from: continuity)
        guard !updates.isEmpty else { return nil }
        return updates.joined(separator: "、") + "已变更，请先在本镜核对定妆和场景。"
    }
}

extension WuMindShortDramaProject {
    public struct EditBeat: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let number: Int
        public let start: Double
        public let end: Double
        public let status: String
    }

    /// Rough-cut positions before transition overlaps. No billing duration is used.
    public var editBeats: [EditBeat] {
        var cursor: Double = 0
        return shots.enumerated().map { index, shot in
            let start = cursor
            cursor += shot.effectiveExportDuration
            let state: String
            if shot.hasPendingVideo { state = "待确认" }
            else if shot.continuityIssue(in: self) != nil { state = "需核对" }
            else if shot.isLocked { state = "已锁定" }
            else if shot.isRendered { state = "已出片" }
            else { state = "待拍摄" }
            return EditBeat(id: shot.id, number: index + 1, start: start, end: cursor, status: state)
        }
    }
}
