# 《裂隙武录》(BladeRift) 真实骨骼与 Cascadeur / 动捕动画生产规范（v1.0）

> **立项硬门槛**：本规范用于彻底拔除「木偶线性插值动作」「披风硬纸板」「穿模重叠」「破防投无交互动作」「暗影兽缺失关键帧」五大硬伤，作为所有外包 / 自研动作师与模型绑骨师的唯一验收合同。

---

## 1. 标准原创骨骼命名规范（100% 去第三方前缀）

所有原创角色必须使用统一 `br_` 前缀骨骼树（1:1 兼容 **Cascadeur AutoPhysics**、**Rokoko / Xsens / OptiTrack 动捕重定向** 与 **Blender 4.x / Maya**），严禁残留任何第三方骨骼名（如 `w_odati_*`、`GSJ`、`mat_shogun_*`、`mat_emperor_*`、`mat_monkey_king_*`、`mat_legion_king_*`）。

### 1.1 核心人体骨骼（必须 100% 匹配，保证双人投技 & 通用受击可跨角色复用）
```text
br_root                         (Y=0 地面原点，仅承载水平位移 Root Motion，禁止旋转倾斜)
└── br_pelvis                   (重心骨，Cascadeur Center of Mass 锚点)
    ├── br_spine_01
    │   └── br_spine_02
    │       └── br_spine_03     (胸腔，呼吸与受击反折核心)
    │           ├── br_neck_01
    │           │   └── br_head
    │           │       ├── br_eye_l
    │           │       ├── br_eye_r
    │           │       ├── br_jaw
    │           │       └── br_hair_01 -> br_hair_02 -> br_hair_03 -> br_hair_04
    │           ├── br_clavicle_l -> br_upperarm_l -> br_forearm_l -> br_hand_l
    │           │   ├── br_weapon_l              (左手兵器挂点 / 副手刀鞘)
    │           │   └── br_thumb/index/middle/ring/pinky_01..03_l
    │           ├── br_clavicle_r -> br_upperarm_r -> br_forearm_r -> br_hand_r
    │           │   ├── br_weapon_r              (主兵器挂点，含 br_blade_base / br_blade_tip 空节点)
    │           │   └── br_thumb/index/middle/ring/pinky_01..03_r
    │           ├── br_cloak_c01 -> br_cloak_c02 -> br_cloak_c03 -> br_cloak_c04 -> br_cloak_c05 -> br_cloak_c06
    │           ├── br_cloak_l01 -> br_cloak_l02 -> br_cloak_l03 -> br_cloak_l04
    │           └── br_cloak_r01 -> br_cloak_r02 -> br_cloak_r03 -> br_cloak_r04
    ├── br_sash_f01 -> br_sash_f02 -> br_sash_f03 -> br_sash_f04   (前摆衣带)
    ├── br_sash_b01 -> br_sash_b02 -> br_sash_b03 -> br_sash_b04   (后摆衣带)
    ├── br_thigh_l -> br_calf_l -> br_foot_l -> br_toe_l
    └── br_thigh_r -> br_calf_r -> br_foot_r -> br_toe_r
```

### 1.2 硬性布料蒙皮约束（彻底终结「硬纸板披风」）
- **披风 / 战裙 / 飘带严禁直接蒙皮到 `br_chest` 或 `br_pelvis`！**
- 披风必须至少具备 **3 列 × 4–6 节独立物理骨骼链**（`br_cloak_c01..06`、`br_cloak_l01..04`、`br_cloak_r01..04`），权重平滑过渡，确保既可承载 Cascadeur Secondary Motion 烘焙，也可在运行时叠加 60Hz Verlet 惯性风阻。
- **武器挂点**：每把主武器必须在 `br_weapon_r` 下挂出 `br_blade_base` 与 `br_blade_tip` 两个空节点，用于运行时精准生成 3D 刀光拖尾与火星撞击点。

---

## 2. Cascadeur / 动捕动画动力学红线（彻底消灭「木偶挥手」）

1. **统一 60 FPS 逐帧烘焙**：导出 `.fbx` / `.glb` 时必须以 **60 FPS（最低 30 FPS）** 采样烘焙，严禁 2-key 线性插值或低于 24 FPS 的稀疏曲线。
2. **三段式武术动力学曲线（Anticipation → Whip Snap → Follow-Through）**：
   - **前摇（Anticipation）**：占总帧数 22%–32%，重心下沉、肩膀/腰胯反向蓄力（给玩家清晰读招空间）。
   - **爆发鞭甩（Whip Snap）**：占总帧数 12%–18%，由髋→脊柱→肩→肘→腕依次传导，**武器命中帧（Peak Frame）必须落在速度峰值帧**，并在 `DuelChar_<hero>.json` 中显式标注 `attackPeakFrame`。
   - **制动收势（Follow-Through & Settle）**：命中后兵器惯性过冲 4–6 帧再经核心肌肉刹停，双脚落地必须有膝盖微屈缓冲（Squash & Settle），禁止生硬瞬停。
3. **碰撞与穿模底线**：
   - 所有近战攻击、跳跃、攀棍动画必须遵守 `br_root` 地面高度 `Y >= 0`（除非明确为浮空/攀棍动画，且起跳前 4 帧必须有蹲伏起跳准备、落地后 5 帧必须有屈膝缓冲）。
   - **双人配对投技（Paired Throw）**：`throw_front_atk` 与 `throw_front_vic` 必须在 Cascadeur 同场景双人同步制作！第 0 帧两人间距固定 `0.95m`，锁定手部抓握衣领/肩部接触帧、过肩抛摔弧线与砸地帧完全一一对齐。

---

## 3. 单英雄 52 条强制动画清单（Shot List）

> 其中 **核心 36 条**对应当前引擎现有 `ClipRole`，**旗舰必补 16 条（标注 `[FLAGSHIP]`）**直击录屏暴露的配对投技、真实受击、倒地受身、攀棍缓冲、暗影爆发与 KO 演出。

| 分类 | Clip 名称（严格小写） | 目标帧数 (60fps) | 循环 | 动力学与视觉验收要点 |
| :--- | :--- | :---: | :---: | :--- |
| **基础移动 (10)** | `idle` | 120 | 是 | 重心呼吸起伏 + 武器微沉 + 披风微摆 |
| | `walk` | 48 | 是 | 武者滑步逼近，脚掌扎实踏地无滑步 |
| | `backstep` | 44 | 是 | 戒备后撤步，上身始终保持防守朝向 |
| | `guard` | 60 | 是 | 持械斜格挡架势，重心压低 |
| | `jump` | 54 | 否 | 4 帧蹲伏起跳 → 滞空收腿 → 5 帧屈膝缓冲落地 |
| | `dash_forward` | 28 | 否 | 低重心前冲突进，前脚蹬地 |
| | `dash_back` | 26 | 否 | 爆发后撤步，拉出身位 |
| | `roll_forward` | 36 | 否 | 贴地前滚翻受身，肩背过地流畅 |
| | `roll_back` | 36 | 否 | 后滚翻脱离墙角 |
| | `intro_salute` `[FLAGSHIP]` | 96 | 否 | 开局亮兵刃/抱拳/拄剑起手特写演出 |
| **基础兵器连段 (8)** | `light1` | 30 | 否 | 快起手（前摇 ≤8 帧），清脆收刀 |
| | `light2` | 34 | 否 | 衔接 `light1` 末端顺势反手斩 |
| | `finisher` | 52 | 否 | 三连终结重斩，强拧腰惯性制动 |
| | `heavy` | 58 | 否 | 蓄力大劈/重刺，清晰 10 帧重前摇 |
| | `heavy_charge` | 40 | 是 | 蓄力拉满姿态，肌肉紧绷微颤 |
| | `weapon_forward` | 42 | 否 | 突刺/前踏斩，带前冲步幅 |
| | `weapon_up` | 40 | 否 | 对空上挑斩，重心由低拔高 |
| | `weapon_down` | 42 | 否 | 低扫腿/贴地横削，压低受击框 |
| | `weapon_back` | 44 | 否 | 回身反手旋斩 / 棍花格挡姿态 |
| **腿法 (5)** | `kick` | 28 | 否 | 近身快正蹬/提膝撞 |
| | `kick_forward` | 38 | 否 | 飞膝/踏步侧踹 |
| | `kick_up` | 36 | 否 | 高鞭腿（专打头部） |
| | `kick_down` | 34 | 否 | 贴地扫堂腿 |
| | `kick_back` | 40 | 否 | 回旋后摆腿 |
| **双人配对投技 (4)** | `throw_front_atk` `[FLAGSHIP]` | 72 | 否 | 抓领 → 过肩重摔（0.95m 对齐 `throw_front_vic`） |
| | `throw_front_vic` `[FLAGSHIP]` | 72 | 否 | 被抓失衡 → 腾空翻转 → 背部重拍石板反弹 |
| | `throw_back_atk` `[FLAGSHIP]` | 74 | 否 | 绕背换位背摔（0.95m 对齐 `throw_back_vic`） |
| | `throw_back_vic` `[FLAGSHIP]` | 74 | 否 | 换位被掀翻砸地受击 |
| **真实受击与防御 (9)** | `hit` | 24 | 否 | 中段受击胸腹内凹 + 脚步后滑半步 |
| | `hit_head` | 28 | 否 | 爆头受击颈部二阶甩头 + 护头踉跄 |
| | `hit_low` | 26 | 否 | 下段扫中膝盖微屈失衡 |
| | `guard_block_recoil` `[FLAGSHIP]` | 20 | 否 | 格挡硬吃重击：持械双臂震颤后退 |
| | `parry_deflect_recoil` `[FLAGSHIP]` | 26 | 否 | 完美弹反：顺势挑开敌刃、露出破绽反击架势 |
| | `guard_break_stagger` `[FLAGSHIP]` | 54 | 否 | 破防大硬直：兵器弹飞、双臂大开踉跄 |
| | `wall_splat_impact` `[FLAGSHIP]` | 46 | 否 | 撞墙反弹：背部猛撞墙面滑落半跪 |
| | `air_launch_juggle` `[FLAGSHIP]` | 40 | 否 | 浮空受击：仰身失重抛物线 |
| | `parry_counter_flash` `[FLAGSHIP]` | 38 | 否 | 弹反后高速拔刀/反击突刺 |
| **倒地、受身与胜负 (7)** | `knockdown` | 44 | 否 | 物理击飞翻滚砸地（禁止平板横拍！） |
| | `ground_roll_recovery` `[FLAGSHIP]` | 34 | 否 | 落地瞬间顺势侧滚受身起身 |
| | `getup` | 42 | 否 | 单手撑地提膝跃起恢复战斗架势 |
| | `wakeup_kick` | 40 | 否 | 倒地鲤鱼打挺剪刀脚反踢 |
| | `ko_dramatic_fall` `[FLAGSHIP]` | 84 | 否 | KO 慢镜头专用：兵器脱手、失力跪倒扑地 |
| | `victory` | 110 | 否 | 甩刀收鞘 / 拄棒远眺电影感结算特写 |
| | `showroom_flourish` `[FLAGSHIP]` | 68 | 否 | 大厅轻触演武专属挥兵致意动作 |
| **英雄专属技与大招 (9)** | `skill1` | 56 | 否 | 英雄招牌技 1（飞镖/锁链/突进/棍扫） |
| | `skill2` | 64 | 否 | 英雄招牌技 2（**严禁 0 帧空轨！**） |
| | `ultimate` | 96 | 否 | 暗影绝杀大招（配运镜焦点骨 `br_cam_focus`） |
| | `hero_sig_1` (`shogun_fierce` / `emperor_transition` / `legion_revive` / `monkey_climb_pillar`) | 72–96 | 否 | 变身爆发 / 撑柱跃顶（含起跳蓄力与踩顶稳姿） |
| | `hero_sig_2` (`shogun_despotism` / `beast_shadow_pounce` / `shadow_ranged_chain` / `monkey_climb_stance`) | 60–90 | 否 | 柱顶稳姿 / 暗影兽扑杀 / 霸主锁链 |
| | `hero_sig_3` (`pillar_slam_land` / `beast_roar_burst` `[FLAGSHIP]`) | 54 | 否 | 高空砸地深蹲缓冲 / 暗影兽仰天嘶吼爆发 |

---

## 4. 动作元数据 Sidecar 协议（`DuelChar_<hero>.json`）

每个英雄 GLB 同目录必须附带同名 `.json` 元数据，使打击定帧、刀光拖尾、脚步灰尘与真实 Foley 音效精确锁定到动捕峰值帧：

```json
{
  "schemaVersion": 2,
  "heroId": "mofeng",
  "heightMeters": 1.84,
  "rigStandard": "bladerift_v1",
  "embeddedWeapons": true,
  "facingYawOffsetDeg": 0.0,
  "bladeBone": "br_weapon_r",
  "bladeBaseNode": "br_blade_base",
  "bladeTipNode": "br_blade_tip",
  "clothChains": ["br_cloak_c01", "br_cloak_l01", "br_cloak_r01", "br_sash_f01"],
  "clipEvents": {
    "light1": { "fps": 60, "peakFrame": 9, "hitWindow": [8, 13], "trailWindow": [6, 16], "whooshFrame": 6 },
    "heavy":  { "fps": 60, "peakFrame": 22, "hitWindow": [20, 27], "trailWindow": [16, 31], "whooshFrame": 15, "dustFrame": 23 },
    "throw_front_atk": { "fps": 60, "grabFrame": 12, "slamFrame": 46, "pairedVictimClip": "throw_front_vic" }
  }
}
```

---

## 5. 自动化入库验收命令

所有动作师交付的 `.glb` 在合并前必须通过零报错质检：

```bash
# 旗舰原创 IP 验收（强制 52 条完整动作 + 原创 br_ 骨架 + 多节软披风 + 切线）
python3 ArtPipeline/Animation/validate_animation_glb.py path/to/DuelChar_hero.glb --profile flagship --original-ip

# 兼容现有 4 英雄骨骼的增量动作审计（立刻定位 0 帧坏轨、缺披风骨、缺通道）
python3 ArtPipeline/Animation/validate_animation_glb.py path/to/DuelChar_hero.glb --profile compat
```
