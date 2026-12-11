import Foundation
#if canImport(SwiftUI)
import SwiftUI
#if canImport(ReplayKit) && canImport(UIKit)
import ReplayKit
import UIKit

private struct DuelReplayPreviewBox: @unchecked Sendable {
    let controller: RPPreviewViewController
}
#endif

struct DuelWarriorVariantOption: Identifiable, Equatable, Sendable {
    let id: Int
    let baseHeroSlot: Int
    let variantCode: Int
    let nameZh: String
    let titleZh: String
    let stanceZh: String
    let specialtyZh: String
    let counterTipZh: String
    let sealChar: String
    let rangeStat: Int
    let shredStat: Int
    let mobilityStat: Int
}

struct DuelChronicleNode: Identifiable, Equatable, Sendable {
    let id: String
    let chapter: Int
    let titleZh: String
    let modifierZh: String
    let bossHeroSlot: Int
    let bossVariantCode: Int
    let enemyHpBps: Int
    let rewardIngots: Int
}

struct DuelMartialBounty: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let titleZh: String
    let targetCount: Int
    var progress: Int
    let rewardIngots: Int
    var claimed: Bool
}

struct DuelBladeForgeLoadout: Codable, Equatable, Sendable {
    var steelPatternIdx: Int = 0
    var tsubaMottoIdx: Int = 0
    var bladeTrailIdx: Int = 0
    var parryChimeIdx: Int = 0

    static let steelNames = ["寒铁流云钢", "赤霄陨铁纹", "墨玉雷鸣钢", "白金龙鳞锻"]
    static let steelCosts = [0, 180, 320, 520]
    static let mottoNames = ["铭文·迎刃止水", "铭文·一闪天律", "铭文·破势无双", "铭文·裂隙宗师"]
    static let mottoCosts = [0, 150, 280, 480]
    static let trailNames = ["水墨残影刀光", "苍雷电弧刀光", "赤焰流火刀光", "霜月寒芒刀光"]
    static let trailCosts = [0, 220, 360, 560]
    static let chimeNames = ["古琴泛音金石声", "龙泉清越剑鸣", "玄铁洪钟震音"]
    static let chimeCosts = [0, 160, 300]
}

@MainActor
final class DuelEsportsEcosystemStore: ObservableObject {
    static let shared = DuelEsportsEcosystemStore()

    static let allWarriorVariants: [DuelWarriorVariantOption] = [
        DuelWarriorVariantOption(id: 0, baseHeroSlot: 0, variantCode: 0, nameZh: "吴庸", titleZh: "天律剑尊", stanceZh: "居合天律态", specialtyZh: "收刀闪光 Just-Frame 目押叠满三层天律雷罚", counterTipZh: "谨防其收刀闪光帧抢动，贴身打断蓄势", sealChar: "律", rangeStat: 4, shredStat: 4, mobilityStat: 4),
        DuelWarriorVariantOption(id: 1, baseHeroSlot: 0, variantCode: 1, nameZh: "吴庸", titleZh: "天律剑尊", stanceZh: "霸道雷狱态", specialtyZh: "正面霸道吞噬来袭刀锋并转化为高额暗影气", counterTipZh: "不可盲目正面重劈，改用指令投破其吞噬", sealChar: "雷", rangeStat: 4, shredStat: 5, mobilityStat: 3),
        DuelWarriorVariantOption(id: 2, baseHeroSlot: 0, variantCode: 2, nameZh: "墨鸢", titleZh: "悬丝傀儡师", stanceZh: "悬丝银针态", specialtyZh: "1.12x 高速立回牵制，中远距离封锁突进线", counterTipZh: "耐心前推迎刃识破银针，切忌急躁空挥", sealChar: "丝", rangeStat: 5, shredStat: 3, mobilityStat: 5),
        DuelWarriorVariantOption(id: 3, baseHeroSlot: 0, variantCode: 3, nameZh: "墨鸢", titleZh: "悬丝傀儡师", stanceZh: "木甲夹击态", specialtyZh: "场中布设木甲偶坐标，将敌夹于中间享 +18% 夹击重创", counterTipZh: "利用前滚翻越过木甲偶判定线，打破双身夹击", sealChar: "偶", rangeStat: 5, shredStat: 4, mobilityStat: 4),

        DuelWarriorVariantOption(id: 4, baseHeroSlot: 1, variantCode: 0, nameZh: "徐骁", titleZh: "北凉铁骑统帅", stanceZh: "重骑破阵态", specialtyZh: "持续前压叠满 3 层战意后重斩直接无视防御破防", counterTipZh: "用下段轻脚打断其前压步伐，不让战意叠满", sealChar: "阵", rangeStat: 4, shredStat: 5, mobilityStat: 3),
        DuelWarriorVariantOption(id: 5, baseHeroSlot: 1, variantCode: 1, nameZh: "徐骁", titleZh: "北凉铁骑统帅", stanceZh: "轻刃游击态", specialtyZh: "舍弃厚甲换取迅捷突刺与高频差合确反追击", counterTipZh: "保持中距刃尖立回，提防其突然前冲抢投", sealChar: "骑", rangeStat: 4, shredStat: 4, mobilityStat: 4),
        DuelWarriorVariantOption(id: 6, baseHeroSlot: 1, variantCode: 2, nameZh: "裴烈", titleZh: "玄铁重盾卫", stanceZh: "玄铁盾卫态", specialtyZh: "重击启动前 14 帧自带玄铁盾面当身格挡并回架势", counterTipZh: "见其举盾切勿轻重连点，用近身摔投或下段破盾", sealChar: "盾", rangeStat: 3, shredStat: 5, mobilityStat: 2),
        DuelWarriorVariantOption(id: 7, baseHeroSlot: 1, variantCode: 3, nameZh: "裴烈", titleZh: "玄铁重盾卫", stanceZh: "弃盾巨锤态", specialtyZh: "主动弃盾或残血触发 1.38x 恐怖碎势，三锤震碎满防", counterTipZh: "绝不可消极死防，必须以【→前+防】迎刃识破反制", sealChar: "锤", rangeStat: 3, shredStat: 5, mobilityStat: 3),

        DuelWarriorVariantOption(id: 8, baseHeroSlot: 2, variantCode: 0, nameZh: "孙登", titleZh: "灵猿棍圣", stanceZh: "栖棍凌空态", specialtyZh: "立棍腾空完全免疫下段扫堂，俯冲重棍奇袭头顶", counterTipZh: "在其栖棍瞬间用对空重斩击断长棍触发跌落大硬直", sealChar: "猿", rangeStat: 5, shredStat: 3, mobilityStat: 5),
        DuelWarriorVariantOption(id: 9, baseHeroSlot: 2, variantCode: 1, nameZh: "孙登", titleZh: "灵猿棍圣", stanceZh: "疯魔扫堂态", specialtyZh: "极速上下段棍花连环择，专破站立死防对手", counterTipZh: "观察收棍重心下沉动作提前蹲防下段", sealChar: "棍", rangeStat: 4, shredStat: 4, mobilityStat: 5),
        DuelWarriorVariantOption(id: 10, baseHeroSlot: 2, variantCode: 2, nameZh: "沈青霓", titleZh: "御风伞刃客", stanceZh: "张伞御风态", specialtyZh: "跃起下落可开伞缓降滞空变轨，诱骗对手对空挥空", counterTipZh: "等其开伞缓降落点固定后再上前差合确反", sealChar: "伞", rangeStat: 4, shredStat: 3, mobilityStat: 5),
        DuelWarriorVariantOption(id: 11, baseHeroSlot: 2, variantCode: 3, nameZh: "沈青霓", titleZh: "御风伞刃客", stanceZh: "合伞刺剑态", specialtyZh: "1.15x 全场最快步速与合伞细剑刃尖甜蜜点暴击", counterTipZh: "压缩场地将其逼入版边，限制其进退拉扯空间", sealChar: "霓", rangeStat: 4, shredStat: 4, mobilityStat: 5),

        DuelWarriorVariantOption(id: 12, baseHeroSlot: 3, variantCode: 0, nameZh: "刘泉纬", titleZh: "幽冥诡毒宗", stanceZh: "诡毒暗刃态", specialtyZh: "命中注入蛇毒灰血持续腐蚀，唯有主动反攻方可解毒", counterTipZh: "中毒后越退死得越快，看准破绽果断突进命中净化", sealChar: "毒", rangeStat: 3, shredStat: 4, mobilityStat: 4),
        DuelWarriorVariantOption(id: 13, baseHeroSlot: 3, variantCode: 1, nameZh: "刘泉纬", titleZh: "幽冥诡毒宗", stanceZh: "狂兽血爪态", specialtyZh: "即使对手防住爪击仍可汲取 12% 生命，以攻代守", counterTipZh: "果断使用破势刚体斩顶掉轻爪压制反推版边", sealChar: "爪", rangeStat: 3, shredStat: 4, mobilityStat: 5),
        DuelWarriorVariantOption(id: 14, baseHeroSlot: 3, variantCode: 2, nameZh: "萧断魂", titleZh: "双钩锁命客", stanceZh: "离合双钩态", specialtyZh: "中远距钩刃回收帧强行将后退龟防之敌拉近 0.34m", counterTipZh: "后退防不住双钩拉拽，主动前压踏入内圈拼帧数", sealChar: "钩", rangeStat: 5, shredStat: 4, mobilityStat: 4),
        DuelWarriorVariantOption(id: 15, baseHeroSlot: 3, variantCode: 3, nameZh: "萧断魂", titleZh: "双钩锁命客", stanceZh: "锁链绞杀态", specialtyZh: "近身锁链缠颈高破势压迫，配合三择锷迫合极度致命", counterTipZh: "被拉近瞬间果断拆投或下蹲轻击抢先手", sealChar: "锁", rangeStat: 4, shredStat: 5, mobilityStat: 3)
    ]

    static let chronicleNodes: [DuelChronicleNode] = [
        DuelChronicleNode(id: "c1_n1", chapter: 1, titleZh: "第一章·暮霭竹林哨", modifierZh: "首幕薄雾 · 墨鸢双身木甲偶夹击试炼", bossHeroSlot: 0, bossVariantCode: 3, enemyHpBps: 10500, rewardIngots: 120),
        DuelChronicleNode(id: "c1_n2", chapter: 1, titleZh: "第一章·断桥玄铁关", modifierZh: "窄版边震墙高危战 · 裴烈玄铁盾当身", bossHeroSlot: 1, bossVariantCode: 2, enemyHpBps: 11400, rewardIngots: 150),
        DuelChronicleNode(id: "c2_n1", chapter: 2, titleZh: "第二章·惊雷御风阁", modifierZh: "次幕暴雨湿地 · 沈青霓空中开伞变轨", bossHeroSlot: 2, bossVariantCode: 2, enemyHpBps: 12200, rewardIngots: 180),
        DuelChronicleNode(id: "c2_n2", chapter: 2, titleZh: "第二章·锁命幽冥廊", modifierZh: "反龟防拉拽战 · 萧断魂离合双钩绞杀", bossHeroSlot: 3, bossVariantCode: 2, enemyHpBps: 13000, rewardIngots: 220),
        DuelChronicleNode(id: "c3_n1", chapter: 3, titleZh: "终章·赤裂天守无双战", modifierZh: "三幕赤裂天幕 · 天律宗师双流派终极试炼", bossHeroSlot: 0, bossVariantCode: 1, enemyHpBps: 14200, rewardIngots: 320)
    ]

    @Published var selectedP1WarriorId: Int {
        didSet { UserDefaults.standard.set(selectedP1WarriorId, forKey: "br20.p1WarriorId") }
    }
    @Published var selectedP2WarriorId: Int {
        didSet { UserDefaults.standard.set(selectedP2WarriorId, forKey: "br20.p2WarriorId") }
    }
    @Published var selectedP1VariantCode: Int {
        didSet { UserDefaults.standard.set(selectedP1VariantCode, forKey: "br20.p1VariantCode") }
    }
    @Published var selectedP2VariantCode: Int {
        didSet { UserDefaults.standard.set(selectedP2VariantCode, forKey: "br20.p2VariantCode") }
    }
    @Published var ghostChallengeEnabled: Bool = false
    @Published var isCupMatchActive: Bool = false
    @Published var activeChronicleNodeId: String? = nil

    @Published var playerGhostPackedCode: Int {
        didSet { UserDefaults.standard.set(playerGhostPackedCode, forKey: "br20.ghostCode") }
    }
    @Published var cupRoundIndex: Int {
        didSet { UserDefaults.standard.set(cupRoundIndex, forKey: "br20.cupRound") }
    }
    @Published var cupChampionships: Int {
        didSet { UserDefaults.standard.set(cupChampionships, forKey: "br20.cupTitles") }
    }
    @Published var rankPointsLP: Int {
        didSet { UserDefaults.standard.set(rankPointsLP, forKey: "br20.rankLP") }
    }
    @Published var forgeIngots: Int {
        didSet { UserDefaults.standard.set(forgeIngots, forKey: "br20.forgeIngots") }
    }
    @Published var unlockedForgeKeys: Set<String> {
        didSet { UserDefaults.standard.set(Array(unlockedForgeKeys), forKey: "br20.unlockedForge") }
    }
    @Published var clearedChronicleIds: Set<String> {
        didSet { UserDefaults.standard.set(Array(clearedChronicleIds), forKey: "br20.chronicles") }
    }
    @Published var bounties: [DuelMartialBounty] {
        didSet {
            if let data = try? JSONEncoder().encode(bounties) {
                UserDefaults.standard.set(data, forKey: "br20.bounties")
            }
        }
    }
    @Published var forgeLoadout: DuelBladeForgeLoadout {
        didSet {
            if let data = try? JSONEncoder().encode(forgeLoadout) {
                UserDefaults.standard.set(data, forKey: "br20.forge")
            }
        }
    }
    @Published var isRecordingHighlight: Bool = false
    @Published var statusBannerZh: String = ""

    private init() {
        let ud = UserDefaults.standard
        self.selectedP1WarriorId = ud.integer(forKey: "br20.p1WarriorId")
        let savedP2Id = ud.object(forKey: "br20.p2WarriorId") as? Int ?? 4
        self.selectedP2WarriorId = savedP2Id
        self.selectedP1VariantCode = ud.integer(forKey: "br20.p1VariantCode")
        self.selectedP2VariantCode = ud.object(forKey: "br20.p2VariantCode") as? Int ?? 0
        let savedGhost = ud.integer(forKey: "br20.ghostCode")
        self.playerGhostPackedCode = savedGhost > 0 ? savedGhost : 0x1A96A59E
        self.cupRoundIndex = ud.integer(forKey: "br20.cupRound")
        self.cupChampionships = ud.integer(forKey: "br20.cupTitles")
        self.rankPointsLP = ud.object(forKey: "br20.rankLP") as? Int ?? 1200
        self.forgeIngots = ud.object(forKey: "br20.forgeIngots") as? Int ?? 260
        let savedUnlocks = ud.stringArray(forKey: "br20.unlockedForge") ?? ["steel_0", "motto_0", "trail_0", "chime_0"]
        self.unlockedForgeKeys = Set(savedUnlocks)
        let savedNodes = ud.stringArray(forKey: "br20.chronicles") ?? []
        self.clearedChronicleIds = Set(savedNodes)

        if let bData = ud.data(forKey: "br20.bounties"),
           let decodedB = try? JSONDecoder().decode([DuelMartialBounty].self, from: bData),
           !decodedB.isEmpty {
            self.bounties = decodedB
        } else {
            self.bounties = [
                DuelMartialBounty(id: "b_style_s", titleZh: "单局达成【无双 S】以上武技评级", targetCount: 1, progress: 0, rewardIngots: 160, claimed: false),
                DuelMartialBounty(id: "b_parry_3", titleZh: "实战累计完成 3 次【→前+防】迎刃识破", targetCount: 3, progress: 0, rewardIngots: 180, claimed: false),
                DuelMartialBounty(id: "b_stance_win", titleZh: "使用 2.0 新流派变体赢下 2 场对决", targetCount: 2, progress: 0, rewardIngots: 220, claimed: false)
            ]
        }

        if let data = ud.data(forKey: "br20.forge"),
           let decoded = try? JSONDecoder().decode(DuelBladeForgeLoadout.self, from: data) {
            self.forgeLoadout = decoded
        } else {
            self.forgeLoadout = DuelBladeForgeLoadout()
        }
    }

    var rankTitleZh: String {
        switch rankPointsLP {
        case ..<1100: return "青铜剑侍"
        case 1100..<1450: return "玄铁武师"
        case 1450..<1850: return "金印宗师"
        case 1850..<2300: return "天守大宗师"
        default: return "裂隙无双"
        }
    }

    var nextRankFloorLP: Int {
        switch rankPointsLP {
        case ..<1100: return 1100
        case 1100..<1450: return 1450
        case 1450..<1850: return 1850
        case 1850..<2300: return 2300
        default: return max(2600, rankPointsLP + 200)
        }
    }

    static func warriorOption(forId id: Int) -> DuelWarriorVariantOption {
        let clamped = max(0, min(allWarriorVariants.count - 1, id))
        return allWarriorVariants[clamped]
    }

    static func styleGradeLabel(for grade: Int) -> String {
        switch grade {
        case 1: return "破"
        case 2: return "凌"
        case 3: return "绝"
        case 4: return "无双"
        case 5: return "神技"
        default: return ""
        }
    }

    static func styleGradeSubtitle(for grade: Int) -> String {
        switch grade {
        case 1: return "C · 初露锋芒"
        case 2: return "B · 刀势凌厉"
        case 3: return "A · 绝妙立回"
        case 4: return "S · 天下无双"
        case 5: return "SSS · 天律神技"
        default: return ""
        }
    }

    func applyP1Warrior(_ opt: DuelWarriorVariantOption) {
        selectedP1WarriorId = opt.id
        selectedP1VariantCode = opt.variantCode
    }

    func applyP2Warrior(_ opt: DuelWarriorVariantOption) {
        selectedP2WarriorId = opt.id
        selectedP2VariantCode = opt.variantCode
    }

    var ghostShareToken: String {
        String(format: "BR2-%08X", playerGhostPackedCode & 0x3FFFFFFF)
    }

    func importGhostShareToken(_ token: String) -> Bool {
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "BR2-", with: "")
        guard let val = Int(cleaned, radix: 16), val > 0 else { return false }
        playerGhostPackedCode = val & 0x3FFFFFFF
        statusBannerZh = "已载入武魂真身印记 \(ghostShareToken)"
        return true
    }

    var currentCupStageNameZh: String {
        switch cupRoundIndex {
        case 0: return "八强淘汰赛 · 第一轮"
        case 1: return "四强半决赛 · 第二轮"
        default: return "武道杯巅峰总决赛"
        }
    }

    func handleMatchCompleted(playerWon: Bool, peakStyleGrade: Int = 2, parryCount: Int = 0, learnedGhostCode: Int = 0) {
        if learnedGhostCode > 0 {
            playerGhostPackedCode = learnedGhostCode & 0x3FFFFFFF
        }
        let styleBonusIngots = max(15, peakStyleGrade * 22)
        let winIngots = playerWon ? 65 : 25
        forgeIngots += styleBonusIngots + winIngots

        let lpDelta = playerWon ? (32 + peakStyleGrade * 6) : -max(8, 22 - peakStyleGrade * 3)
        rankPointsLP = max(800, rankPointsLP + lpDelta)

        for i in bounties.indices {
            if bounties[i].id == "b_style_s" && peakStyleGrade >= 4 {
                bounties[i].progress = min(bounties[i].targetCount, bounties[i].progress + 1)
            } else if bounties[i].id == "b_parry_3" && parryCount > 0 {
                bounties[i].progress = min(bounties[i].targetCount, bounties[i].progress + parryCount)
            } else if bounties[i].id == "b_stance_win" && playerWon && selectedP1VariantCode >= 1 {
                bounties[i].progress = min(bounties[i].targetCount, bounties[i].progress + 1)
            }
        }

        if let nodeId = activeChronicleNodeId {
            activeChronicleNodeId = nil
            if playerWon, !clearedChronicleIds.contains(nodeId) {
                clearedChronicleIds.insert(nodeId)
                let bonus = Self.chronicleNodes.first(where: { $0.id == nodeId })?.rewardIngots ?? 150
                forgeIngots += bonus
                statusBannerZh = "讨伐成功！首通奖励 +\(bonus) 玄铁精粹"
            }
        }

        if isCupMatchActive {
            isCupMatchActive = false
            if playerWon {
                if cupRoundIndex >= 2 {
                    cupChampionships += 1
                    cupRoundIndex = 0
                    forgeIngots += 300
                    statusBannerZh = "登顶周末八人快闪武道杯！获 +300 玄铁精粹（累计 \(cupChampionships) 冠）"
                } else {
                    cupRoundIndex += 1
                    statusBannerZh = "晋级 \(currentCupStageNameZh)！"
                }
            } else {
                cupRoundIndex = 0
                statusBannerZh = "武道杯惜败止步，已结算 +\(styleBonusIngots + winIngots) 玄铁精粹"
            }
        }
    }

    func claimBounty(_ id: String) {
        guard let idx = bounties.firstIndex(where: { $0.id == id }) else { return }
        guard bounties[idx].progress >= bounties[idx].targetCount, !bounties[idx].claimed else { return }
        bounties[idx].claimed = true
        forgeIngots += bounties[idx].rewardIngots
        statusBannerZh = "已领取悬赏赏金 +\(bounties[idx].rewardIngots) 玄铁精粹"
    }

    func unlockOrEquipForgeItem(category: String, index: Int, cost: Int) {
        let key = "\(category)_\(index)"
        if !unlockedForgeKeys.contains(key) {
            guard forgeIngots >= cost else {
                statusBannerZh = "玄铁精粹不足（需 \(cost)，当前 \(forgeIngots)）"
                return
            }
            forgeIngots -= cost
            unlockedForgeKeys.insert(key)
        }
        switch category {
        case "steel": forgeLoadout.steelPatternIdx = index
        case "motto": forgeLoadout.tsubaMottoIdx = index
        case "trail": forgeLoadout.bladeTrailIdx = index
        case "chime": forgeLoadout.parryChimeIdx = index
        default: break
        }
        statusBannerZh = "已装配名匠锻造外观"
    }

    func markChronicleCleared(_ nodeId: String) {
        clearedChronicleIds.insert(nodeId)
    }

    func toggleHighlightRecording() {
        #if canImport(ReplayKit) && canImport(UIKit)
        let recorder = RPScreenRecorder.shared()
        guard recorder.isAvailable else {
            statusBannerZh = "当前设备环境暂不支持 ReplayKit 录制"
            return
        }
        if recorder.isRecording {
            recorder.stopRecording { previewVC, _ in
                let box = previewVC.map { DuelReplayPreviewBox(controller: $0) }
                Task { @MainActor in
                    let store = DuelEsportsEcosystemStore.shared
                    store.isRecordingHighlight = false
                    store.statusBannerZh = "高光切片已生成，可一键分享至抖音/B站"
                    if let vc = box?.controller,
                       let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
                       let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? scene.windows.first?.rootViewController {
                        var top = root
                        while let presented = top.presentedViewController { top = presented }
                        top.present(vc, animated: true)
                    }
                }
            }
        } else {
            recorder.startRecording { _ in
                Task { @MainActor in
                    let store = DuelEsportsEcosystemStore.shared
                    store.isRecordingHighlight = RPScreenRecorder.shared().isRecording
                    store.statusBannerZh = store.isRecordingHighlight ? "正在录制高光对局..." : "未能启动高光录制"
                }
            }
        }
        #endif
    }
}
#endif

private struct DuelReplayPreviewBox: @unchecked Sendable {
    let controller: RPPreviewViewController
}
#endif

struct DuelWarriorVariantOption: Identifiable, Equatable, Sendable {
    let id: Int
    let baseHeroSlot: Int
    let variantCode: Int
    let nameZh: String
    let stanceZh: String
    let specialtyZh: String
}

struct DuelChronicleNode: Identifiable, Equatable, Sendable {
    let id: String
    let chapter: Int
    let titleZh: String
    let modifierZh: String
    let bossVariantCode: Int
    let enemyHpBps: Int
}

struct DuelBladeForgeLoadout: Codable, Equatable, Sendable {
    var steelPatternIdx: Int = 0
    var tsubaMottoIdx: Int = 0
    var bladeTrailIdx: Int = 0
    var parryChimeIdx: Int = 0

    static let steelNames = ["寒铁流云钢", "赤霄陨铁纹", "墨玉雷鸣钢", "白金龙鳞锻"]
    static let mottoNames = ["铭文·迎刃止水", "铭文·一闪天律", "铭文·破势无双", "铭文·裂隙宗师"]
    static let trailNames = ["水墨残影刀光", "苍雷电弧刀光", "赤焰流火刀光", "霜月寒芒刀光"]
    static let chimeNames = ["古琴泛音金石声", "龙泉清越剑鸣", "玄铁洪钟震音"]
}

@MainActor
final class DuelEsportsEcosystemStore: ObservableObject {
    static let shared = DuelEsportsEcosystemStore()

    static let allWarriorVariants: [DuelWarriorVariantOption] = [
        DuelWarriorVariantOption(id: 0, baseHeroSlot: 0, variantCode: 0, nameZh: "吴庸", stanceZh: "居合天律态", specialtyZh: "收枪目押三层雷罚"),
        DuelWarriorVariantOption(id: 1, baseHeroSlot: 0, variantCode: 1, nameZh: "吴庸", stanceZh: "霸道雷狱态", specialtyZh: "正面吞噬转暗影气"),
        DuelWarriorVariantOption(id: 2, baseHeroSlot: 0, variantCode: 2, nameZh: "墨鸢", stanceZh: "悬丝银针态", specialtyZh: "中远高机动牵制"),
        DuelWarriorVariantOption(id: 3, baseHeroSlot: 0, variantCode: 3, nameZh: "墨鸢", stanceZh: "木甲夹击态", specialtyZh: "双身傀儡夹击判定线"),
        DuelWarriorVariantOption(id: 4, baseHeroSlot: 1, variantCode: 0, nameZh: "徐骁", stanceZh: "重骑破阵态", specialtyZh: "前压叠满三层破防"),
        DuelWarriorVariantOption(id: 5, baseHeroSlot: 1, variantCode: 1, nameZh: "徐骁", stanceZh: "轻刃游击态", specialtyZh: "高速突进差合追击"),
        DuelWarriorVariantOption(id: 6, baseHeroSlot: 1, variantCode: 2, nameZh: "裴烈", stanceZh: "玄铁盾卫态", specialtyZh: "重击启动带盾面当身"),
        DuelWarriorVariantOption(id: 7, baseHeroSlot: 1, variantCode: 3, nameZh: "裴烈", stanceZh: "弃盾巨锤态", specialtyZh: "残血/弃盾 1.38x 碎势"),
        DuelWarriorVariantOption(id: 8, baseHeroSlot: 2, variantCode: 0, nameZh: "孙登", stanceZh: "栖棍凌空态", specialtyZh: "立棍规避下段突袭"),
        DuelWarriorVariantOption(id: 9, baseHeroSlot: 2, variantCode: 1, nameZh: "孙登", stanceZh: "疯魔扫堂态", specialtyZh: "高低段连续择压制"),
        DuelWarriorVariantOption(id: 10, baseHeroSlot: 2, variantCode: 2, nameZh: "沈青霓", stanceZh: "张伞御风态", specialtyZh: "空中开伞滞空变轨"),
        DuelWarriorVariantOption(id: 11, baseHeroSlot: 2, variantCode: 3, nameZh: "沈青霓", stanceZh: "合伞刺剑态", specialtyZh: "极速突刺高伤确反"),
        DuelWarriorVariantOption(id: 12, baseHeroSlot: 3, variantCode: 0, nameZh: "刘泉纬", stanceZh: "诡毒暗刃态", specialtyZh: "蛇毒灰血逼迫抢攻"),
        DuelWarriorVariantOption(id: 13, baseHeroSlot: 3, variantCode: 1, nameZh: "刘泉纬", stanceZh: "狂兽血爪态", specialtyZh: "格挡吸血强行换血"),
        DuelWarriorVariantOption(id: 14, baseHeroSlot: 3, variantCode: 2, nameZh: "萧断魂", stanceZh: "离合双钩态", specialtyZh: "回收钩刃拉拽龟防"),
        DuelWarriorVariantOption(id: 15, baseHeroSlot: 3, variantCode: 3, nameZh: "萧断魂", stanceZh: "锁链绞杀态", specialtyZh: "近身碎势三段锁投")
    ]

    static let chronicleNodes: [DuelChronicleNode] = [
        DuelChronicleNode(id: "c1_n1", chapter: 1, titleZh: "第一章·暮霭竹林哨", modifierZh: "首幕薄雾 · 墨鸢悬丝傀儡守关", bossVariantCode: 3, enemyHpBps: 10500),
        DuelChronicleNode(id: "c1_n2", chapter: 1, titleZh: "第一章·断桥窄版边", modifierZh: "版边破势震墙高危战 · 裴烈重盾", bossVariantCode: 2, enemyHpBps: 11500),
        DuelChronicleNode(id: "c2_n1", chapter: 2, titleZh: "第二章·暴雨惊雷阁", modifierZh: "次幕雷雨湿地 · 沈青霓御风伞刃", bossVariantCode: 2, enemyHpBps: 12200),
        DuelChronicleNode(id: "c2_n2", chapter: 2, titleZh: "第二章·锁命回廊", modifierZh: "后撤拉拽试炼 · 萧断魂双钩绞杀", bossVariantCode: 3, enemyHpBps: 13000),
        DuelChronicleNode(id: "c3_n1", chapter: 3, titleZh: "终章·赤裂天守决战", modifierZh: "三幕裂隙天幕 · 双流派宗师武魂", bossVariantCode: 1, enemyHpBps: 14500)
    ]

    @Published var selectedP1VariantCode: Int {
        didSet { UserDefaults.standard.set(selectedP1VariantCode, forKey: "br20.p1VariantCode") }
    }
    @Published var selectedP2VariantCode: Int {
        didSet { UserDefaults.standard.set(selectedP2VariantCode, forKey: "br20.p2VariantCode") }
    }
    @Published var ghostChallengeEnabled: Bool = false
    @Published var isCupMatchActive: Bool = false
    @Published var playerGhostPackedCode: Int {
        didSet { UserDefaults.standard.set(playerGhostPackedCode, forKey: "br20.ghostCode") }
    }
    @Published var cupRoundIndex: Int {
        didSet { UserDefaults.standard.set(cupRoundIndex, forKey: "br20.cupRound") }
    }
    @Published var cupChampionships: Int {
        didSet { UserDefaults.standard.set(cupChampionships, forKey: "br20.cupTitles") }
    }
    @Published var clearedChronicleIds: Set<String> {
        didSet { UserDefaults.standard.set(Array(clearedChronicleIds), forKey: "br20.chronicles") }
    }
    @Published var forgeLoadout: DuelBladeForgeLoadout {
        didSet {
            if let data = try? JSONEncoder().encode(forgeLoadout) {
                UserDefaults.standard.set(data, forKey: "br20.forge")
            }
        }
    }
    @Published var isRecordingHighlight: Bool = false
    @Published var statusBannerZh: String = ""

    private init() {
        let ud = UserDefaults.standard
        self.selectedP1VariantCode = ud.integer(forKey: "br20.p1VariantCode")
        self.selectedP2VariantCode = ud.integer(forKey: "br20.p2VariantCode")
        let savedGhost = ud.integer(forKey: "br20.ghostCode")
        self.playerGhostPackedCode = savedGhost > 0 ? savedGhost : 0x1A96A59E
        self.cupRoundIndex = ud.integer(forKey: "br20.cupRound")
        self.cupChampionships = ud.integer(forKey: "br20.cupTitles")
        let savedNodes = ud.stringArray(forKey: "br20.chronicles") ?? []
        self.clearedChronicleIds = Set(savedNodes)
        if let data = ud.data(forKey: "br20.forge"),
           let decoded = try? JSONDecoder().decode(DuelBladeForgeLoadout.self, from: data) {
            self.forgeLoadout = decoded
        } else {
            self.forgeLoadout = DuelBladeForgeLoadout()
        }
    }

    var ghostShareToken: String {
        String(format: "BR2-%08X", playerGhostPackedCode & 0x3FFFFFFF)
    }

    func importGhostShareToken(_ token: String) -> Bool {
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "BR2-", with: "")
        guard let val = Int(cleaned, radix: 16), val > 0 else { return false }
        playerGhostPackedCode = val & 0x3FFFFFFF
        statusBannerZh = "已载入好友武魂真身码 \(ghostShareToken)"
        return true
    }

    var currentCupStageNameZh: String {
        switch cupRoundIndex {
        case 0: return "八强淘汰赛 (1/3)"
        case 1: return "四强半决赛 (2/3)"
        default: return "周末武道杯总决赛 (3/3)"
        }
    }

    func handleMatchCompleted(playerWon: Bool) {
        guard isCupMatchActive else { return }
        isCupMatchActive = false
        if playerWon {
            if cupRoundIndex >= 2 {
                cupChampionships += 1
                cupRoundIndex = 0
                statusBannerZh = "夺得周末八人快闪武道杯冠军！累计 \(cupChampionships) 冠"
            } else {
                cupRoundIndex += 1
                statusBannerZh = "晋级下一轮：\(currentCupStageNameZh)"
            }
        } else {
            cupRoundIndex = 0
            statusBannerZh = "武道杯止步本轮，可重新报名挑战"
        }
    }

    func markChronicleCleared(_ nodeId: String) {
        clearedChronicleIds.insert(nodeId)
    }

    func toggleHighlightRecording() {
        #if canImport(ReplayKit) && canImport(UIKit)
        let recorder = RPScreenRecorder.shared()
        guard recorder.isAvailable else {
            statusBannerZh = "当前设备环境暂不支持 ReplayKit 录制"
            return
        }
        if recorder.isRecording {
            recorder.stopRecording { previewVC, _ in
                let box = previewVC.map { DuelReplayPreviewBox(controller: $0) }
                Task { @MainActor in
                    let store = DuelEsportsEcosystemStore.shared
                    store.isRecordingHighlight = false
                    store.statusBannerZh = "高光切片已生成，可一键分享至抖音/B站"
                    if let vc = box?.controller,
                       let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
                       let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? scene.windows.first?.rootViewController {
                        var top = root
                        while let presented = top.presentedViewController { top = presented }
                        top.present(vc, animated: true)
                    }
                }
            }
        } else {
            recorder.startRecording { _ in
                Task { @MainActor in
                    let store = DuelEsportsEcosystemStore.shared
                    store.isRecordingHighlight = RPScreenRecorder.shared().isRecording
                    store.statusBannerZh = store.isRecordingHighlight ? "正在录制 2.0 高光对局..." : "未能启动高光录制"
                }
            }
        }
        #endif
    }
}
#endif
