import Foundation

/// Brand, commercial localization, and original Eastern IP warrior identities
/// for the standalone commercial App Store game《止战之殇》(`End of War`, `com.kriswu.bladerift`).
enum DuelBrandIdentity {
    static let isStandaloneGame = true
    static let displayTitle = "止战之殇"
    static let englishTitle = "END OF WAR"
    static let japaneseTitle = "止戦之殤"
    static let bundleIdentifier = "com.kriswu.bladerift"
    static let showsDismissButton = false

    /// Original commercial Eastern wuxia/samurai warrior naming (zh-Hans / en / ja),
    /// decoupled from internal legacy enum/asset keys so saves & prefabs stay compatible.
    struct HeroIdentity: Sendable {
        let zhName: String
        let enName: String
        let jaName: String
        let zhTitle: String
        let enTitle: String
        let jaTitle: String
        let zhWeapon: String
        let enWeapon: String

        var localizedName: String {
            let lang = Locale.preferredLanguages.first?.lowercased() ?? "zh"
            if lang.hasPrefix("ja") { return jaName }
            if lang.hasPrefix("en") { return enName }
            return zhName
        }

        var localizedTitle: String {
            let lang = Locale.preferredLanguages.first?.lowercased() ?? "zh"
            if lang.hasPrefix("ja") { return jaTitle }
            if lang.hasPrefix("en") { return enTitle }
            return zhTitle
        }
    }

    static let wuYong = HeroIdentity(
        zhName: "吴庸", enName: "Wu Yong", jaName: "呉庸",
        zhTitle: "居合影刃", enTitle: "Shadow Iaido", jaTitle: "居合影刃",
        zhWeapon: "玄影太刀", enWeapon: "Shadow Odachi"
    )
    static let xuXiao = HeroIdentity(
        zhName: "徐骁", enName: "Xu Xiao", jaName: "徐驍",
        zhTitle: "破军重剑", enTitle: "Crimson Warblade", jaTitle: "破軍大剣",
        zhWeapon: "破军重剑", enWeapon: "War Greatsword"
    )
    static let sunDeng = HeroIdentity(
        zhName: "孙登", enName: "Sun Deng", jaName: "孫登",
        zhTitle: "镇岳灵棍", enTitle: "Pillar Monk", jaTitle: "鎮岳棍僧",
        zhWeapon: "镇岳金棍", enWeapon: "Pillar Staff"
    )
    static let liuQuanwei = HeroIdentity(
        zhName: "刘泉纬", enName: "Liu Quanwei", jaName: "劉泉緯",
        zhTitle: "噬影双宗", enTitle: "Abyssal Sovereign", jaTitle: "噬影双宗",
        zhWeapon: "幽影双锋", enWeapon: "Abyssal Claws"
    )

    static func identity(for hero: DuelGame.Hero) -> HeroIdentity {
        switch hero {
        case .wuYong: return wuYong
        case .gale: return xuXiao
        case .ember: return sunDeng
        case .liu: return liuQuanwei
        }
    }
}
