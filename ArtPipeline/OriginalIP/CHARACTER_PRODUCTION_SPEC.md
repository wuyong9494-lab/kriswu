# 《裂隙武录》(BladeRift) 原创 3D 英雄资产制作规范（对标《暗影格斗 4》零塑料感标准）

> **目标**：彻底清零 App Store 4.1 / 5.2 版权隐患，同时确保每一套 100% 原创 IP 角色、兵器与舞台在金属质感、织物垂感、皮肤次表面散射与动态表现上**全面达到或超越《暗影格斗 4》主机级移动端质感**。

## 1. 版权与资产清零原则
- **100% 原创建模与原画**：所有模型、UV、贴图、骨骼蒙皮、面部 BlendShapes 与动捕/Cascadeur 动画须由团队自制或签署完整买断著作权的外包交付（留存 Blender/Maya `.blend`/`.ma`、Substance Painter `.spp` 与原始动捕 `.fbx` 源文件）。
- **命名规范**：所有材质以 `br_<hero>_<part>` 命名（例如 `br_mofeng_armor`、`br_mofeng_cloth`、`br_mofeng_weapon`、`br_mofeng_skin`），禁止残留任何第三方项目前缀。

## 2. 拓扑、法线与面部规范（彻底消灭脸部阴影黑块与蜡像感）
| 项目 | 硬性指标 |
| :--- | :--- |
| **全身三角面预算** | 英雄主体 + 兵器 `28,000 – 42,000 tris`（其中头部/面部 `6,500 – 9,500 tris`） |
| **法线绕序** | 头部与皮肤网格 **100% 一致朝外（0% 反转三角面）**，封闭无破洞，`doubleSided = false` |
| **显式切线（TANGENT）** | 导出 GLB 时必须勾选 **Export Tangents (MikkTSpace)**，彻底杜绝屏幕空间偏导法线接缝 |
| **面部表情 BlendShapes** | 必备 24 个核心变形目标（眨眼、怒吼、咬牙、受击痛楚、凝视、唇形微张）+ 独立左右眼球骨骼（支持战斗视线锁定对手） |
| **布料与长发骨骼** | 披风/衣摆/发带至少 2 条 4 节独立物理骨骼链（命名含 `cloak`/`sash`/`hair`） |

## 3. 反「塑料质感」PBR 贴图硬性标准（Substance Painter → glTF 2.0 导出）
1. **标准 glTF 2.0 ORM 打包（严禁输出 Unity Smoothness！）**：
   - `R` = **Baked Ambient Occlusion**（必须在 glTF JSON 同步绑定 `occlusionTexture`）
   - `G` = **Roughness（物理粗糙度，非 Smoothness！）**
   - `B` = **Metallic（金属度，严格二值化：布料/皮革/皮肤 = 0，锻钢/古金 = 230–255）**
2. **各材质区间校准红线**：
   - **锻钢 / 兵刃 / 重甲**：`Metallic 0.90–1.00`，`Roughness 0.16–0.36`（刃口与倒角 `0.14–0.22`，锤打凹面 `0.30–0.40`），带细微拉丝划痕与边缘磨损高光；
   - **丝绸 / 织锦 / 羊毛披风 / 战裙**：`Metallic 0.00`，`Roughness 0.78–0.96`（严禁低于 `0.72`！），法线贴图叠加高频织物纹理；
   - **做旧皮革 / 束带**：`Metallic 0.00`，`Roughness 0.62–0.78`；
   - **东方写实皮肤**：`Metallic 0.00`，`Roughness` T 区 `0.48–0.54`、面颊 `0.62–0.70`，Albedo 去油光且匹配战甲整体电影写实色调（避免照片直贴造成的恐怖谷割裂）；
   - **舞台石板 / 苔土 / 古木**：`Metallic 0.00`（铁制火盆除外），`Roughness 0.82–0.95`，仅局部雨水洼允许低粗糙度。
3. **色彩克制（禁止玩具高饱和）**：
   - BaseColor 95 分位亮度 `<= 0.80`，平均饱和度 `<= 0.52`——黄金须为**暗古鎏金**而非柠檬黄，红袍须为**沉稳绛红**而非荧光红。
4. **法线贴图极性**：统一 **OpenGL (+Y Up)**，16-bit 烘焙后降采样至 8-bit Linear 打包。

## 4. 自动化入库验收门禁
每一版新资产在合并进工程前，必须通过自动化质检脚本零报错：
```bash
python3 ArtPipeline/OriginalIP/verify_sf4_pbr_quality.py path/to/br_hero_mofeng.glb --strict
```
