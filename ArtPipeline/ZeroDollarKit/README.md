# 《止战之殇》$0 四极武道 · 免费顶级素材一键接入指南

本工程已经完整内置：
- **Unity 端**：[`SF4ZeroDollarPackBuilder.cs`](../../UnityDuelArena/Assets/Scripts/Editor/SF4ZeroDollarPackBuilder.cs)（自动扫描、模糊匹配动画名、生成带 `iKPass = true` + 上半身受击叠加层 `UpperBodyRecoil` 的 Humanoid `AnimatorController` 并绑定 `SF4HumanoidMocapDriver`）、[`SF4HumanoidMocapDriver.cs`](../../UnityDuelArena/Assets/Scripts/Combat/SF4HumanoidMocapDriver.cs)（内置双足地面 IK 防滑步/防悬空）、[`SF4HeadgearRig.cs`](../../UnityDuelArena/Assets/Scripts/Combat/SF4HeadgearRig.cs)（可手动戴上/摘下的东方头饰系统）。
- **iOS 端**：大厅 3D 展示台 + 战斗暂停菜单均已内置一键 **戴上 / 摘下头饰** 开关，支持独立记忆四位角色的头饰穿戴状态，摘下后 100% 清晰露出真人头像。

---

## 5 分钟免费下载放包路径（放入私有资产仓 `kriswu-duel-private-assets`）

在私有资产仓根目录建立以下子目录，直接把下载的 `.fbx` / `.glb` / `.wav` 放进去并推送，CI 下次打包时会自动编译为 `Resources/ZeroDollarPacks/<Hero>/<Hero>_HumanoidHero.prefab`：

```text
CommercialPacks/ZeroDollar/
├── Animations/
│   ├── WuYong_Katana/            # 吴庸：MoCap Online Free T.C. Sword + Mixamo Pro Great Sword + Qi Gong FREE02
│   ├── XuXiao_SwordShield/       # 徐骁：Mixamo Pro Sword and Shield Pack + RPG Character Mecanim FREE
│   ├── SunDeng_MartialArts/      # 孙登：Mixamo MMA / Muay Thai / Boxing / Capoeira + Fighter Pack Bundle FREE
│   └── LiuQuanwei_ShadowReaver/  # 刘泉纬：Mixamo Pro Melee Axe + Pro Magic + FREE Mudra Mocap Samples
├── Characters/
│   ├── WuYong/                   # 可选：带 Humanoid 骨架的新身体 FBX（无则保留现有真人头身体）
│   ├── XuXiao/                   # 可选：Mixamo Paladin WProp J Nordstrom（With Skin, FBX for Unity）
│   ├── SunDeng/                  # 可选：武僧/格斗家 Humanoid 身体 FBX
│   └── LiuQuanwei/               # 可选：Mixamo Nightshade / 暗影兜帽行者 Humanoid FBX
├── Weapons/
│   ├── WuYong/                   # High Res PBR Sword and Sheath（太刀 + 刀鞘）
│   ├── XuXiao/                   # 战剑 + 鸢盾 PBR
│   ├── SunDeng/                  # 护手 / 缠拳带
│   └── LiuQuanwei/               # Axe Realistic PBR Free（暗影巨斧）
└── Audio/
    └── SonnissGDC/               # Sonniss GDC 免费商用音效包（兵器撞击、破风、拳脚肉感 WAV）
```

## 导出设置（Mixamo / Unity Asset Store）
1. **Mixamo 动画**：Format 选 `FBX for Unity (.fbx)`，Skin 选 `Without Skin`，FPS 选 `60`，Keyframe Reduction 选 `none`。
2. **Mixamo 角色身体**：Format 选 `FBX for Unity (.fbx)`，Skin 选 `With Skin`，Pose 选 `T-Pose`。
3. **可拆卸头饰命名约定**（若未来替换自制模型）：将头盔、斗笠、面具子网格命名为 `headgear_*`（例如 `headgear_kasa_hat`、`headgear_oni_mask`、`headgear_war_helm`），`SF4HeadgearRig` 会自动接管开关，无需改一行代码！
4. **合规红线**：仅允许商业可用 $0 许可（Mixamo、MoCap Online 免费商用包、Unity Asset Store 免费标准许可、Sketchfab CC-BY 4.0 / CC0、Poly Haven / AmbientCG CC0、Sonniss GDC）。禁止放入 `CC-BY-NC` 或非商用学术集。
