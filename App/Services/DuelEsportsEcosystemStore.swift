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
