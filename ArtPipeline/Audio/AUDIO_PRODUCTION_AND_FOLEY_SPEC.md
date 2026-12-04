# 《裂隙武录》(BladeRift) 真实实录 Foley 音效、人声与动态配乐生产规范（v1.0）

> **立项硬门槛**：彻底淘汰纯代码数学波形合成（电子弹珠 / 塑料敲击听感），全面切换为 **真实录音棚 Foley 采样（每类打击 3–4 条轮播变体）+ 真人武者发力/吼声 + 实录东方战鼓与管弦分层配乐**。

---

## 1. 技术母带硬指标（Mastering Redlines）

| 指标 | 打击 / 动作 SFX | 人声 / 吼叫 VO | 动态交互配乐 BGM |
| :--- | :--- | :--- | :--- |
| **入库源文件格式** | `48 kHz / 16-bit 或 24-bit Mono/Stereo WAV` | `48 kHz / 16-bit Mono WAV` | `48 kHz / 24-bit Stereo WAV`（打包压 `CAF/M4A 192kbps`） |
| **前置静音红线** | **`<= 5 ms`**（硬性！确保与定帧 Hit-Stop 零延迟对齐） | `<= 12 ms` | 无缝循环首尾交叉渐变 `0 click` |
| **峰值上限** | `-1.0 dBTP`（严禁削波 `0 dBFS`） | `-1.5 dBTP` | `-1.0 dBTP` |
| **目标响度** | 短冲击瞬态清晰，低频 `50–120 Hz` 饱满扎实 | `-16 LUFS` | 集成 `-14 LUFS`（与 SFX 留足 `6 dB` 动态空间） |
| **防机关枪轮播** | **高频触发 Cue 必须提供 `3–4` 条不同实录变体**（`_01`..`_04`） | 每类至少 `3` 条 | 4 层同步分轨无缝交叉淡入 |

---

## 2. 29 项核心战斗 Cue 实录 Foley 交付清单（合计 96 条 WAV）

所有文件放入 `App/Resources/DuelAudio/SFX/`，严格按 `<cueName>_01.wav` 命名，直接无缝覆盖 [`DuelOriginalAudioPCM.Cue`](file:///home/antigravity/wuyong9494-lab/kriswu/Sources/ShiftCore/DuelOriginalAudioPCM.swift) 的全部 29 项槽位：

| 分组 | Cue ID（严格一致） | 变体数 | 真实 Foley 声音设计参考（对标《暗影格斗 4》） |
| :--- | :--- | :---: | :--- |
| **兵刃挥风 (3)** | `bladeWhooshLight` | 4 | 细竹条/碳纤维鞭急速破空 + 轻微钢刃哨音 |
| | `bladeWhooshHeavy` | 4 | 沉重铁棍/重剑低频空气撕裂（`120–350 Hz` 饱满风压） |
| | `kickWhoosh` | 3 | 厚布料衣袖急速抽风 + 脚掌切空气声 |
| **肉体与重甲打击 (4)** | `hitLight` | 4 | 拳套/木棒击打厚牛皮沙袋 + 轻微护甲皮革闷响 |
| | `hitHeavy` | 4 | 三层叠加：低频胸腔重击 (`60–110 Hz`) + 湿重肉体击打 + 铁片护甲震动 |
| | `headHit` | 3 | 干脆骨感脆响 + 轻微耳鸣高频瞬态（爆头独有辨识度） |
| | `criticalHit` | 3 | 重击底鼓 Sub-Drop (`45 Hz`) + 金属碎裂锐音 + 空气炸裂 |
| **格挡与破防 (2)** | `blockClang` | 4 | 真铁剑对劈实录（高密度非谐金属泛音 + 短促铁锈刮擦，绝非纯正弦钟声） |
| | `guardBreak` | 3 | 重盾/重甲被劈裂震飞 + 玻璃/瓷片微碎高频 + 低频泄气冲击 |
| **投技与环境 (3)** | `throwSlam` | 3 | 重装护甲人体砸在青石板上（沉闷低频砸地 + 碎石滚落 + 铠甲哗啦散响） |
| | `footstepStone` | 4 | 软底战靴踩踏干石板（干脆短促 `<80ms`，防连踩浑浊） |
| | `rollClothArmor` | 3 | 厚粗布袍 + 皮革甲片摩擦翻滚声 |
| **英雄招牌兵器 (7)** | `odachiSlice` | 3 | 野太刀拔刀破风 + 锋利斩肉撕裂感（吴庸） |
| | `axeCleave` | 3 | 重斧劈柴/重铁斩断沉重闷劈 |
| | `greatswordChime` | 3 | 巨剑重挥低沉钢鸣 + 拖地火星刮石（徐骁） |
| | `ninjatoTwinSlice` | 3 | 双短刃高速连切清脆钢音 |
| | `emperorBeastClaw` | 4 | **肉食野兽利爪撕裂皮革 + 暗影低频能量嘶嘶声（刘泉纬暗影兽专用）** |
| | `legionChainRattle` | 3 | 粗重实心铁链甩动抽打 + 锁环撞击（徐骁锁链） |
| | `monkeyStaffCrack` | 4 | **实心硬木/包铜齐眉棍高速抽击 + 巨柱砸地石板炸裂（孙登金箍棒/神柱）** |
| **暗影与形态觉醒 (5)** | `shadowActivate` | 3 | 反向吸气低频拉升（Riser）→ 暗影能量爆裂 + 冰裂晶体余韵 |
| | `shadowSubBass` | 2 | 40–65 Hz 电影院级暗影低频震动铺底 |
| | `lightForm` | 2 | 铜磬/编钟清澈圣光泛音 + 暖风升腾 |
| | `flameForm` | 2 | 真喷火器/火把呼啸爆燃 + 炭火噼啪 |
| | `midnightPhase` | 2 | 空灵风洞瞬移消散声 |
| **预警与赛事仪式 (3)** | `unblockableWarn` | 2 | 尖锐冷钢出鞘预警提示音（150ms 黄金可读性） |
| | `roundGong` | 2 | 真实大铜锣（Chau Gong）实录重敲 + 自然长衰减 |
| | `koFinishBoom` | 2 | 电影级大太鼓（Taiko）+ 慢镜降调低频冲击波 |
| **真人武者人声 (2+)** | `vocalEffortLight` | 4 | 真人配音演员发力短促喝声（男女/重装声线区分，拒绝共振峰机器人声） |
| | `vocalHurt` | 4 | 真人受击闷哼 / 痛呼 + 暗影兽形态独立低吼变体 |

---

## 3. 6 轨动态东方管弦 / 战鼓配乐（`App/Resources/DuelAudio/BGM/`）

所有实战 BGM 轨道采用**相同 BPM（建议 `116 BPM`）与小节长度对齐**，引擎按战况实时交叉混音：

1. `bgm_lobby_sanctuary.m4a`（90–120s 无缝循环）：尺八 + 弱奏古筝 + 远山风声 + 寺庙深沉木鱼，营造静谧肃杀展厅氛围。
2. `bgm_combat_base.m4a`（64 小节循环）：低音大提琴节奏铺底 + 干脆中音战鼓 + 三味线/琵琶轮指。
3. `bgm_combat_intense.m4a`（与 base 严格对齐，残血 `<35%` 或决胜局淡入）：大型日本太鼓/中国大堂鼓齐奏 + 铜管齐鸣 + 急促弦乐扫弦。
4. `bgm_shadow_surge.m4a`（暗影形态 / 暗影兽变身期间叠加）：低频脉冲合成器 + 诡异擦弦泛音 + 暗影风声。
5. `bgm_prologue_cinematic.m4a`（60s 序章专用）：前 15s 压迫铺垫 → 弹反慢镜抽空留白 → 暗影觉醒高潮爆发。
6. `bgm_victory_stinger.m4a`（4–6s 一次性收尾）：KO 慢镜后沉稳铜锣 + 古弦收音。

---

## 4. 商用合法实录音效采买与外包落地方案（零版权风险）

### 方案 1：独立团队高性价比商用库采买（最快 3 天落地，总预算约 ¥3,000 – ¥8,000）
- **Boom Library（100% 商用买断，无版税）**：
  - *Medieval Weapons*（刀剑互劈、拔刀、巨剑、重棍、盔甲碰撞，直接拉满冷兵器质感）
  - *Martial Arts*（真实拳脚破空、沙袋重击、骨折爆头、道服翻滚）
  - *Creatures / Magic*（暗影兽利爪撕裂、低吼、暗影能量爆发）
- **Sonniss GDC Free Game Audio Bundles（官方年度免费商用包，0 元合法商用）**：可免费补齐大量石板脚步、锁链、衣料、火盆、自然风声与环境底噪。
- **东方实录战乐**：在 **AudioJungle / Pond5 / 制片帮（商用买断授权）** 采购 3 首同风格实录太鼓+尺八+琵琶配乐（留存完整电子授权证书 PDF 备 Apple 审核），或找国内游戏音频工作室定制 2 首分层交互战乐（约 ¥6,000–¥12,000）。

### 方案 2：声音设计师一站式外包（约 2 周，¥15,000 – ¥30,000）
- 直接将本文档 + `validate_and_pack_audio.py` 发给专职游戏音效师，按清单交付 96 条 WAV + 6 条 BGM 分轨 + 著作权买断协议，脚本一键自动验收零退回。

---

## 5. 自动化入库验收命令

```bash
# 生成标准目录模板（含 29 个 Cue 命名清单）
python3 ArtPipeline/Audio/validate_and_pack_audio.py --init-template ArtPipeline/Audio/inbox

# 严格验收真实实录音频包并生成 DuelAudioManifest.json
python3 ArtPipeline/Audio/validate_and_pack_audio.py ArtPipeline/Audio/inbox --strict --manifest App/Resources/DuelAudio/DuelAudioManifest.json
```
