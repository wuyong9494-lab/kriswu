import Foundation

/// Canonical Original IP identity, lore, PBR material budgets, and copyright-provenance
/// contract for the standalone flagship martial arts title **《止战之殇》 (End of War)**.
///
/// App Store Guideline 4.1 / 5.2 readiness: every playable champion, weapon, and stage
/// defines an original universe archetype alongside strict anti-plastic PBR validation
/// thresholds enforced by `ArtPipeline/OriginalIP/verify_sf4_pbr_quality.py`.
public enum DuelOriginalIPManifest {
    public static let standaloneAppTitleZH = "止战之殇"
    public static let standaloneAppTitleEN = "End of War"
    public static let standaloneBundleID = "com.kriswu.bladerift"

    public struct MaterialContract: Equatable, Sendable {
        public let primaryMetalRoughnessRange: ClosedRange<Float>
        public let primaryClothRoughnessRange: ClosedRange<Float>
        public let skinRoughnessRange: ClosedRange<Float>
        public let requiresExplicitTangents: Bool
        public let requiresBakedOcclusionTexture: Bool
        public let requiresFacialBlendShapes: Bool
    }

    public struct ChampionSpec: Equatable, Identifiable, Sendable {
        public let hero: DuelGame.Hero
        public let ipCodeName: String
        public let titleZH: String
        public let epitaphZH: String
        public let weaponTitleZH: String
        public let factionZH: String
        public let silhouetteHookZH: String
        public let materialPaletteZH: String
        public let openingQuoteZH: String
        public let victoryQuoteZH: String
        public let contract: MaterialContract

        public var id: String { ipCodeName }
    }

    public static let standardPBRContract = MaterialContract(
        primaryMetalRoughnessRange: 0.14...0.38,
        primaryClothRoughnessRange: 0.76...0.96,
        skinRoughnessRange: 0.56...0.74,
        requiresExplicitTangents: true,
        requiresBakedOcclusionTexture: true,
        requiresFacialBlendShapes: true
    )

    public static let launchChampions: [ChampionSpec] = [
        ChampionSpec(
            hero: .wuYong,
            ipCodeName: "br_hero_wuyong",
            titleZH: "吴庸 · 居合影刃",
            epitaphZH: "玄铁断水，影卫随行",
            weaponTitleZH: "玄铁野太刀 · 寒鸦",
            factionZH: "黑曜武府",
            silhouetteHookZH: "长柄冷钢野太刀 + 战损黑铁胴丸甲 + 破损暗红下摆",
            materialPaletteZH: "哑光炭黑粗布 + 锤纹深灰锻铁 + 暗朱红漆绳",
            openingQuoteZH: "收好你的架势，这一刀不会给你第二次机会。",
            victoryQuoteZH: "刀锋所指，杂念俱寂。",
            contract: standardPBRContract
        ),
        ChampionSpec(
            hero: .liu,
            ipCodeName: "br_hero_liuquanwei",
            titleZH: "刘泉纬 · 噬影双宗",
            epitaphZH: "皇室秘拳，渊兽觉醒",
            weaponTitleZH: "鎏金护手 · 裂渊爪",
            factionZH: "苍穹古朝",
            silhouetteHookZH: "古铜鎏金兽首肩甲 + 哑光绛红织锦战袍 + 暗影异兽形态",
            materialPaletteZH: "做旧古鎏金 + 哑光绛红织锦 + 黑曜石兽角甲壳",
            openingQuoteZH: "让我看看，你能否逼出我体内的暗影之力。",
            victoryQuoteZH: "深渊已归平静，而你倒下了。",
            contract: standardPBRContract
        ),
        ChampionSpec(
            hero: .gale,
            ipCodeName: "br_hero_xuxiao",
            titleZH: "徐骁 · 破军重将",
            epitaphZH: "玄钢巨剑，幽铁锁魂",
            weaponTitleZH: "镇岳重剑 · 断潮",
            factionZH: "铁壁军团",
            silhouetteHookZH: "半人高双手玄钢巨剑 + 铁荆棘背环 + 厚重撕裂羊毛披风",
            materialPaletteZH: "战损冷黑钢 + 哑光炭灰羊毛披风 + 古旧黄铜铆钉",
            openingQuoteZH: "纵使城墙倾塌，铁律亦不可动摇。",
            victoryQuoteZH: "这就是忤逆钢铁的代价。",
            contract: standardPBRContract
        ),
        ChampionSpec(
            hero: .ember,
            ipCodeName: "br_hero_sundeng",
            titleZH: "孙登 · 镇岳棍僧",
            epitaphZH: "神铁定海，踏云破阵",
            weaponTitleZH: "定海玄铁棍 · 破云",
            factionZH: "云巅灵宗",
            silhouetteHookZH: "朱漆盘龙玄铁长棍 + 兽面鎏金肩铠 + 黛青战裙",
            materialPaletteZH: "锤打古金铜甲 + 哑光黛青织锦 + 暗朱漆木雕龙纹",
            openingQuoteZH: "站稳了，别被一棍扫出石阶！",
            victoryQuoteZH: "痛快！下一场谁来接我这一棍？",
            contract: standardPBRContract
        )
    ]

    public static func spec(for hero: DuelGame.Hero) -> ChampionSpec {
        launchChampions.first(where: { $0.hero == hero }) ?? launchChampions[0]
    }
}

/// Pure-Swift per-hero toggleable Eastern headgear contract shared between Lobby 3D preview,
/// persisted user preferences, Unity launch payload, and live in-match headgear toggling.
public enum DuelHeroHeadgear {
    public static func bitIndex(for hero: DuelGame.Hero) -> Int {
        switch hero {
        case .wuYong: return 0
        case .gale: return 1
        case .ember: return 2
        case .liu: return 3
        }
    }

    /// Signature headgear display title for each warrior (removable to reveal full personal head).
    public static func title(for hero: DuelGame.Hero) -> String {
        switch hero {
        case .wuYong: return "斗笠鬼面"
        case .gale: return "玄铁重盔"
        case .ember: return "蒙面战带"
        case .liu: return "幽冥鬼面"
        }
    }

    public static func shortActionLabel(for hero: DuelGame.Hero, worn: Bool) -> String {
        worn ? "已戴·\(title(for: hero))" : "已摘·显露真容"
    }

    public static func pauseButtonLabel(for hero: DuelGame.Hero, worn: Bool) -> String {
        worn ? "摘下\(title(for: hero))" : "戴上\(title(for: hero))"
    }

    /// Default hiddenMask = 0 means all 4 heroes wear headgear by default.
    public static func isWorn(for hero: DuelGame.Hero, hiddenMask: Int) -> Bool {
        (hiddenMask & (1 << bitIndex(for: hero))) == 0
    }

    public static func setting(worn: Bool, for hero: DuelGame.Hero, in hiddenMask: Int) -> Int {
        let bit = 1 << bitIndex(for: hero)
        return worn ? (hiddenMask & ~bit) : (hiddenMask | bit)
    }

    public static func toggling(for hero: DuelGame.Hero, in hiddenMask: Int) -> Int {
        hiddenMask ^ (1 << bitIndex(for: hero))
    }
}

