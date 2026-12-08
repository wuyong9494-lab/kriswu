# BladeRift SF4 Unity URP 战斗引擎（路线一 · 100% 免费）

本目录是 **《裂隙对决》路线一（Unity Personal 免费版 + URP + UAAL `UnityFramework.xcframework`）** 的完整源码与资源工程，目标是在 **零软件付费** 的前提下，将打击特效、后处理质感与动作冲击力推进到《暗影格斗 4：竞技场》原版的 **70%–80%**。

## 为什么必须切到 Unity URP（而不是继续在 SceneKit 上修补）
- **真 Dual-Kawase HDR Bloom + ACES 电影色调映射**：`SF4HitFeelDirector.cs` 驱动 URP Global Volume，普攻暴击、弹反闪光与二段大招开启时真泛光过曝而不发灰。
- **真屏幕空间空气折射扭曲（`_CameraOpaqueTexture`）**：`SF4_ShockwaveDistortion.shader` 在命中/破防/大招起手瞬间扭曲背后整个 3D 场景并附带 RGB 色散。
- **3D 弯弧刀光网格 + 双层噪声溶解**：`M_VFX_CrescentSlash3D.obj` / `M_VFX_WideHorizontalArc3D.obj` + `SF4_BladeSlash3D.shader`，彻底告别平片纸片感。
- **64 帧 8×8 序列帧特效**：锻钢火星、暗影墨雾、暗雷电弧、筋斗金云（全部由 `Tools/generate_sf4_vfx_assets.py` 零版权免费烘焙到 `Assets/Resources/VFX/`）。
- **定制角色金属/皮肤 PBR Shader**：`SF4_HeroPBR.shader` 叠加曲率锻钢擦边高光、各向异性刀锋反光、3/4 皮肤次表面柔光包裹与受击瞬白闪光。
- **零体积膨胀**：嵌入 `ShiftReminder.app` 后，Unity 直接读取主 App 包体已有的 `DuelChar_*.glb` / `DuelStage_*.glb`（通过 `glbRootPath`），不重复打两份模型。

## 已内置文件清单
- `Assets/Shaders/`: 5 个自定义 URP HLSL Shader（`SF4_HeroPBR` / `SF4_BladeSlash3D` / `SF4_ShockwaveDistortion` / `SF4_FlipbookVFX` / `SF4_ShadowMistDissolve`）
- `Assets/Resources/VFX/`: 11 个已预烘焙好的 3D VFX 网格与 8×8 高清序列帧贴图
- `Assets/Scripts/Core/`: `SF4CombatTypes.cs`、`SF4NativeBridge.cs`（iOS UAAL 双向桥）、`SF4ArenaBootstrap.cs`（glTFast 异步加载 + 灯光管线）
- `Assets/Scripts/Combat/`: `SF4FighterController.cs`（实时 FK 武器骨骼胶囊段采样 + 弹簧受击后仰）、`SF4CombatEngine.cs`（60Hz 弹反/破防/摔投/二段大招/防穿模 Z 轴分道）
- `Assets/Scripts/VFX/`: `SF4VFXPool.cs`（零 GC 对象池，时间定格期间仍按 `unscaledDeltaTime` 60fps 播放爆闪）、`SF4HitFeelDirector.cs`（0.42s 时间定格 + 0.22x 慢动作 3/4 环绕镜头 + 3.40s 双聚光灯开场）
- `Assets/Scripts/Editor/SF4iOSFrameworkBuilder.cs`: 命令行一键生成 URP Asset、注册防裁剪 Shader 并导出 `UnityFramework.xcframework` 专用 Xcode 工程
- `Tools/blender_retexture_heroes.py`: 免费 Blender 4.x 批处理脚本，为 4 位主角 GLB 烘焙 AO 缝隙与微表面凹凸法线

## 如何 0 元解锁云端自动打包并直传 TestFlight（仅需 3 分钟一次配置）
GitHub Actions 云端流水线 `.github/workflows/unity-uaal-ios.yml` 已写好，只需给仓库配置 **免费的 Unity Personal 许可证 Secret (`UNITY_LICENSE`)** 即可全自动云端编出 `UnityFramework.xcframework`、合入 `ShiftReminder` 并上传 TestFlight：

1. 在电脑上免费下载 **Unity Hub** 并登录免费个人账号（Unity Personal 免费额度覆盖年收入 20 万美元以下所有个人/团队）。
2. 在 Unity Hub → Preferences → Licenses 中点 **Add → Get a free personal license** 激活个人免费许可。
3. 取出本机生成的 `.ulf` 许可文件内容：
   - **macOS**: `/Library/Application Support/Unity/Unity_lic.ulf`
   - **Windows**: `C:\ProgramData\Unity\Unity_lic.ulf`
4. 打开 GitHub 仓库 `Settings → Secrets and variables → Actions → New repository secret`，依次配置 **3 个免费个人版必需的 Secret**（GameCI v4 官方激活校验要求）：
   - `UNITY_LICENSE`：粘贴整个 `Unity_lic.ulf` 的 XML 内容
   - `UNITY_EMAIL`：激活该许可的 Unity 账号邮箱
   - `UNITY_PASSWORD`：该 Unity 账号密码（如用 Google/Apple 第三方登录，可在 `id.unity.com` 设置一次邮箱密码）
   - 复制完 `.ulf` 后建议在本机 Unity Hub 退出登录一次，避免本机占用唯一免费个人席位。
5. 打开仓库 **Actions → `Unity URP SF4 iOS Build & TestFlight` → Run workflow**，等待云端自动完成：
   - 自动注入私有 4 英雄模型包 → Unity 2022.3 LTS Headless 导出 `UnityFramework` → macOS Xcode 编译真机 `UnityFramework.xcframework` → 自动合入 `ShiftReminder` 签名并推送 TestFlight！

> 提示：在 `UNITY_LICENSE` 未配置前，主 App 的常规 CI 与 TestFlight（SceneKit Wave 12 引擎）完全不受影响；一旦 `UnityFramework.xcframework` 随包编入，iOS 客户端会自动通过 `App/Services/DuelUnityBridge.swift` 检测并无缝启用 Unity URP 引擎。
