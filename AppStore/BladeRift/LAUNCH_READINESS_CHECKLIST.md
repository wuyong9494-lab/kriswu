# 《裂隙武录》（BladeRift）App Store 完整上架检查总表

> **Bundle ID**：`com.kriswu.bladerift`  
> **目标平台**：iOS 16.2+（iPhone & iPad 全屏横屏，支持 120Hz ProMotion 与外设手柄）

## 1. 工程与技术门禁（已全部实现并接入自动化验证）

| 检查项 | 实现位置 | 状态 |
| :--- | :--- | :--- |
| 独立 App Target & Scheme (`BladeRift`) | `project.yml`, `BladeRift/` | ✅ CI Release 0 警告编译通过 |
| 1024×1024 无透明通道 RGB AppIcon | `BladeRift/Assets.xcassets/AppIcon.appiconset/AppIcon.png` | ✅ 已生成并接入 |
| 隐私清单 `PrivacyInfo.xcprivacy` | `BladeRift/PrivacyInfo.xcprivacy` | ✅ 已配置 UserDefaults 原因码 `CA92.1` |
| 硬件 16³ ACES Filmic 3D LUT + Metal 电影后处理 | `App/Shaders/DuelCinematicPostProcess.metal`, `App/Services/DuelCinematicPostProcess.swift` | ✅ 已实装并在真机模拟截图核验 |
| SF4 去塑料化 PBR + 锻钢掠射高光 + 0 脸部黑块 | `App/Services/DuelCascadeurCharacter.swift`, `ArtPipeline/OriginalIP/verify_sf4_pbr_quality.py` | ✅ 已实装并逐帧核验 |
| 核心格斗深度：完美弹反 + 极限闪避 + 架势防崩 | `Sources/ShiftCore/DuelGame.swift` | ✅ 60Hz 确定性单元测试全绿 |
| 单人肉鸽爬塔《裂隙九重天》（9 层 + 12 秘卷） | `Sources/ShiftCore/DuelRiftTower.swift`, `App/Services/DuelRiftTowerStore.swift` | ✅ 完整持久化与局内三选一 |
| 宗师连段道场（4 英雄 × 4 阶 = 16 试炼） | `Sources/ShiftCore/DuelComboTrial.swift` | ✅ 实时事件追踪与熟练度奖励 |
| GGPO 级确定性回滚联机核 + 防作弊复演校验 | `Sources/ShiftCore/DuelRollbackEngine.swift` | ✅ 6 帧抖动/乱序逐比特一致验证 |
| 自适应悬浮摇杆 + 自定义键位/画质面板 | `App/Services/DuelControlPreferences.swift`, `App/Views/DuelSourceControls.swift` | ✅ 支持缩放/透明度/灵动&宗师模式 |
| 4 档芯片/温控动态帧率治理 | `App/Services/DuelPerformanceGovernor.swift` | ✅ 监听 `ProcessInfo.thermalState` |
| Apple 生态满配（Game Center / iCloud / StoreKit 2 / ReplayKit） | `App/Services/DuelAppleEcosystem.swift`, `BladeRift/BladeRiftProducts.storekit` | ✅ 零强制登录、零 Pay-to-Win |
| 独立自动化打包与 TestFlight 发布流水线 | `.github/workflows/bladerift-testflight.yml` | ✅ 已配置（需在 ASC 注册 `com.kriswu.bladerift`） |

## 2. 外部商务与美术资产交付门禁（正式对外公开发行前最后 3 步）

> [!IMPORTANT]
> 以下 3 项涉及外部 Apple 账号后台操作与原创 3D 美术外包源文件，代码侧所有接入点与自动化验收脚本已 100% 就绪，完成即可一键公开发布：

1. **App Store Connect 注册独立应用记录**
   - 在 App Store Connect 后台新建 App，Bundle ID 选择 `com.kriswu.bladerift`（主分类 `Games → Action`）；
   - 开启 Game Center 并创建 2 个排行榜（`com.kriswu.bladerift.lb.tower_floor`、`com.kriswu.bladerift.lb.mastery_xp`）及 10 项成就（见 `DuelGameCenterService.AchievementID`）；
   - 按 `BladeRift/BladeRiftProducts.storekit` 配置 4 个纯外观 StoreKit 2 内购项目并上传审核截图；
   - 复制 `METADATA_ZH_HANS.md` 与 `METADATA_EN_US.md` 填入中英文商店详情页，随后手动触发 GitHub Actions `BladeRift Standalone TestFlight Delivery`（勾选 `upload_to_testflight: true`）。

2. **100% 原创 IP 3D 英雄资产替换（Guideline 4.1 / 5.2 红线清零）**
   - 按 `ArtPipeline/OriginalIP/CHARACTER_PRODUCTION_SPEC.md` 验收 4 位原创武者（墨锋 / 蚀渊 / 镇岳 / 凌霄）雕塑 GLB、4K PBR ORM 贴图与动捕骨骼；
   - 交付前强制执行 `python3 ArtPipeline/OriginalIP/verify_sf4_pbr_quality.py <asset.glb>`，确保 **0 塑料误标金属度、0 倒置法线黑块、有效 TBN 切线、合规面数预算**；
   - 将通过验收的原创资产替换进 `App/Resources/DuelCharacters/`（保留原始美术合同、工程源文件和版权凭证以备 Apple 复审）。

3. **录音棚真人配音与分层 Foley 音效替换**
   - 保持 `DuelOriginalAudioPCM.Cue` 与 `DuelOriginalSound` 14 声道空间混响架构不变，将 4 位英雄中英双语台词与钢刃撞击 Foley `.caf/.wav` 资产按对应 Cue 名放入资源包即可无代码改动热切换。
