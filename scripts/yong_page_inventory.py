#!/usr/bin/env python3
"""Static entry-point inventory. Does not build or launch the app, contact services, or read configuration."""
from pathlib import Path
import argparse
import bisect
import collections
import csv
import io
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "docs/Yong-page-inventory.csv"
ROUTES = {
    'YongIdentityView':'WuMind → 我的 → 账号与数据',
    'DutyCityWeather':'值班 → 今天 → 城市天气',
    'DutyStationOverview':'值班 → 发数传计划 → 地面站与运营商 → 地面站位置',
    'DutyTrendPanel':'值班 → 全部功能 → 全年统计 → 趋势对比',
    'WeeklyDecisionsView':'值班 → 部门周工作台 → 周例会 → 记录例会结论',
    'WeeklyBriefLine':'值班 → 部门周工作台 → 更多 → 制作周报与 PPT → 已选工作 → 预览摘要',
    'WeeklyBriefView':'值班 → 部门周工作台 → 更多 → 制作周报与 PPT',
    'CalendarShareRange':'值班 → 日历 → 分享 → 导出日历文件',
    'ScheduleReviewView':'值班 → 今天 → 检测到大幅排班变更 → 核对变更',
    'HoursArchiveSheet':'值班 → 部门周工作台 → 工时填报 → 打开归档',
    'HoursReminderSheet':'值班 → 部门周工作台 → 工时填报 → 提醒同事',
    'WuMindSceneReferencePicker':'WuMind → PPT 或短剧 → 选择 3D 视角',
    'WorkspaceLauncherHomeView':'启动',
    'RootView':'启动 → 工作区路由',
    'RootDutyWorkspaceView':'值班',
    'RootWuMindWorkspaceView':'WuMind',
    'RootGamesWorkspaceView':'首页 → 长按 WuMind → 游戏',
    'RootSheetContentView':'值班 → 通知或快捷入口',
    'WuMindWorkspaceView':'WuMind → 对话',
    'WuMindStudioHubView':'WuMind → 工作台',
    'WuMindWorkbenchView':'WuMind → 工作台 → 全部',
    'WuMindAssetVaultView':'WuMind → 资产',
    'WuMindWorksView':'WuMind → 资产 → 作品库',
    'WuMindWorkDetailSheet':'WuMind → 资产 → 作品库 → 作品详情',
    'WuMindArchivedConversationsSheet':'WuMind → 对话 → 侧栏 → 已归档对话',
    'WuMindGlobalSearchSheet':'WuMind → 工作台 → 全局检索',
    'AIProviderListView':'WuMind → 工作台 → 空间与账户 → 全部工具',
    'AICodeWorkToolsView':'WuMind → 工作台 → 编程、网页或文档',
    'WuMindProfileTabView':'WuMind → 我的',
    'WuMindShortDramaView':'WuMind → 工作台 → 短剧',
    'WuMindPPTStudioView':'WuMind → 工作台 → PPT',
    'WuMindSpatial3DStudioView':'WuMind → 工作台 → 3D',
    'AIImageToolView':'WuMind → 工作台 → 图片',
    'AIVideoToolView':'WuMind → 工作台 → 视频',
    'AILiveCallView':'WuMind → 工作台 → 实时语音',
    'AISpeechToolView':'WuMind → 工作台 → 音频',
    'DeepSeekTenderView':'WuMind → 工作台 → 标书',
    'WuMindAgentWorkspaceView':'WuMind → 工作台 → 智能体',
    'WuMindSettingsSheet':'WuMind → 我的 → Yong 设置',
    'WuMindModelHubSheet':'WuMind → 我的 → 模型中心',
    'WuMindWalletSheet':'WuMind → 我的 → 充值与账单',
    'WuMindAdminBillingView':'值班 → 设置 → 商业计费管理',
    'WuMindAdminUserDetailPage':'值班 → 设置 → 商业计费管理 → 用户与账单 → 用户详情',
    'AllFeaturesView':'值班 → 全部功能',
    'TodayView':'值班 → 今天',
    'DutyGlobeView':'值班 → 今天 → 三维地球',
    'DutyGlobeLauncher':'值班 → 今天、值班推演、回看 → 独立地球与成像分析入口',
    'DutyPlannerView':'值班 → 设置 → 全部功能 → 值班推演',
    'DutyDraftEditor':'值班 → 设置 → 全部功能 → 交接稿 → 选择班次',
    'DepartmentToolsView':'值班 → 部门周工作台 → 看板或更多 → 部门小应用',
    'DutyHandoffView':'值班 → 全部功能 → 交接班报告',
    'DepartmentPlannerView':'值班 → 今天 → 部门周工作台',
    'WeeklyPlannerView':'值班 → 部门周工作台 → 登录后',
    'HoursAdminUnlock':'值班 → 部门周工作台 → 工时填报 → 重新验证管理员',
    'DutyHoursView':'值班 → 部门周工作台 → 工时填报',
    'HoursPreview':'值班 → 部门周工作台 → 工时填报 → 导入上级原表',
    'HoursDetail':'值班 → 部门周工作台 → 工时填报 → 本机任务',
    'HoursMemberSheet':'值班 → 部门周工作台 → 工时填报 → 本机任务 → 名单成员',
    'HoursSummarySheet':'值班 → 部门周工作台 → 工时填报 → 本机任务 → 汇总与原表',
    'HoursProjectSheet':'值班 → 部门周工作台 → 工时填报 → 本机任务 → 查看填报表或成员项目明细',
    'WeeklyPlannerHomeCard':'值班 → 今天 → 部门周工作台卡片',
    'SatOpsLoginForm':'值班 → 部门周工作台 → 登录或改密',
    'CalendarView':'值班 → 日历',
    'StatsHubView':'值班 → 统计',
    'SettingsView':'值班 → 设置',
    'PassPlanView':'值班 → 全部功能 → 发数传计划',
    'PassPlanOperatorsView':'值班 → 发数传计划 → 地面站与运营商',
    'GroundStationRuleEditorView':'值班 → 发数传计划 → 地面站与运营商 → 添加或编辑',
    'GamesHomeView':'WuMind → 工作台 → 游戏',
}
KINDS = {
    'sheet':'面板', 'fullScreenCover':'全屏', 'popover':'浮层', 'alert':'警告框',
    'confirmationDialog':'确认面板', 'contextMenu':'长按菜单', 'Menu':'菜单',
    'fileImporter':'导入', 'fileExporter':'导出', 'photosPicker':'照片选取', 'PhotosPicker':'照片选取',
    'NavigationLink':'导航', 'navigationDestination':'导航目标', 'feature':'功能目录',
    'ShareLink':'分享', 'quickLookPreview':'快速预览', 'SharePreview':'分享预览',
    'DisclosureGroup':'展开面板', 'navigationLink':'导航', 'LocationButton':'定位请求',
}
# Independent layout states rendered without a sheet or navigation link.
STATES = {
    'YearStatsView':['轮组别的人','全员 → 选择类别','全员 → 具体岗位','全员 → 切换升降序','搜索成员'],
    'DutyGlobeView':['模拟数据','本机星历与地面站','星历导入及错误','时间轴与可见圈','数传计划定位'],
    'DutyPlannerView':['时间线','换班推演','交接稿','问班表'],
    'DepartmentToolDetail':['本机登记','离线空表及回执','测试链接','历史版本','审批及统计','导出 Excel'],
    'YongIdentityView':['核验当前账号','验证本人并重新连接','加密备份与设备配对'],
    'DutyCityWeather':['关闭天气','选择城市'],
    'DutyHoursView':['历史月份','导入其他月份原表','首次连接','本机任务','创建重试'],
    'HoursProjectSheet':['已交','全部','新增项目','离职','需核对','原表预览'],
    'HoursMemberSheet':['项目明细','退回重填','核对通过','撤销核对','未交或已退回'],
    'HoursDetail':['月末核对 → 月报草稿','月末核对 → 截止前提醒我核对','汇总与原表','搜索名单','开始核对','提醒未交人员','查看填报表','导出 Excel','启用新项目与离职填报','已交','待交','已核对','需核对','分享群链接','分享邀请卡','复制群链接','分享催报通知','延长截止时间','按原表导出 Excel','生成 Excel'],
    'WuMindShortDramaView': ['剧本', '角色场景', '分镜', '剪辑', '成片'],
    'WuMindPPTStudioView':['新建演示文稿', '当前页预览', '大纲', '本页编辑', '导出与分享'],
    'WuMindSpatial3DStudioView':['场景视口','创作','已选对象','交付文件','场景层级'],
    'WorkspaceLauncherHomeView':['值班', 'WuMind', '长按 WuMind → 游戏'],
    'WuMindAssetVaultView':['作品库', '角色资产库'],
    'WuMindStudioHubView':['全部','视频','短剧','图片'],
    'WuMindWorkbenchView':['搜索工具','创作模板','继续编辑','任务记录','空间与账户','最近作品'],
    'AICodeWorkToolsView':['编程', '网页（同编程）', '文档（办公）'],
    'WuMindWalletSheet':['余额','兑换码','充值','最近账单'],
    'WuMindAdminUserDetailPage':['直接加余额','管理员免充值权限'],
    'WuMindAdminPricingPage':['核对价格变动','启用管理'],
    'SettingsView':['账号与同步','提醒','微信推送','外观与显示','管理员工具'],
    'GroundStationRuleEditorView':['添加地面站','编辑地面站','保存校验','删除确认'],
}
LINKS = {
    'wumind/chat/{uuid}':'当前账号的对话', 'wumind/work/{id}':'当前账号的作品',
    'wumind/works':'作品库', 'wumind/new':'新对话', 'wumind/voice':'实时语音',
    **{'wumind/studio/' + slug: title for slug, title in [
        ('image','画室'),('video','视频'),('ppt','幻灯片'),('3d','3D 空间'),
        ('spatial3d','3D 空间'),('code','编程'),('tender','投标草稿'),('{其他}','工作台'),
    ]},
    'day/{date}':'指定日期', 'managed-calendar/{date}':'人员日历',
    **{'capture/' + slug:title for slug,title in [
        ('photo','拍照'), ('record','录音'), ('note','记一笔'), ('plan','拍数传计划'), ('sync','同步排班'),
    ]},
    'globe':'三维地球', 'duty-plan':'值班推演',
    'forecast':'值班预测', 'rest':'待休变化', 'restTrend':'待休变化',
    'diagnostics':'诊断', 'site':'原网站', 'checklist/{date}':'当天值班详情（缺日期则今天）',
}
# Only describe changes specific to the current review. A shared component is not a page acceptance.
CHANGES = {
    'RootView':'工作区切换响应减少动态效果，底栏测量不再回写启动根视图',
    'RootDutyWorkspaceView':'值班独立测量底栏，键盘状态去重',
    'RootWuMindWorkspaceView':'外部账户底栏单独测量，忽略细小位置变化',
    'RootGamesWorkspaceView':'游戏入口使用紧凑导航栏，保留返回首页',
    'RootSheetContentView':'通知及快捷入口弹窗可见拖动条、滑动收起键盘',
    'RootWorkspaceChromeModifier':'演示提示占用顶部安全区，避免挡住导航',
    'WebLoginView':'网址输入支持键盘前往，加载成功后才允许抓取或同步',
    'DutyBrowserPage':'加载状态、失败重试、空白页与辅助功能提示',
    'SiteWebContent':'网页控制栏与同步操作分开，未完成加载不能使用旧页',
    'DesktopNotesBrowser':'网页状态和导入反馈，键盘及失败重试',
    'SiteCodeFinderView':'加载和失败状态，网页有效后才开放查找',
    'TileGameHomeView':'旅程入口直接可见，挑战码可键盘提交',
    'StarExpeditionHomeView':'大字号纵向排列操作',
    'StarCollectionView':'大字号重排图鉴和收藏操作',
    'StarJourneyHomeView':'大字号重排章节与旅程操作',
    'StarTrialHomeView':'大字号重排试炼控件',
    'StarRailHomeView':'大字收起装饰图、操作重排',
    'StarRailBoardView':'窄屏棋盘与操作区调整',
    'StarRailReplayView':'回放操作随字号换行',
    'ArenaSeasonSheet':'大字分类和任务详情可滚动',
    'ArenaResourcePackView':'紧凑布局改用资源和角色菜单',
    'ArenaResourceMapView':'资源地图可滚动，处理加载失败',
    'WuMindAssetSearchSheet':'跨集素材复制失败反馈、检索空态、大字号按钮重排',
    'WuMindWaveBToolkitSheet':'宣发导出时隔离账号、剧集和过期结果',
    'WuMindDramaShareSheet':'分享文件可用性检查，丢失时可关闭并返回重试',
    'WuMindWorksNavigationContentView':'筛选后清除不可见勾选项、无匹配项仍可退出选择、同步去重',
    'PassPlanHistoryDiffView':'大字使用菜单，限制列表可读宽度、收键盘',
    'StatsHubView':'统计分类随字号改为菜单',
    'RecorderSheet':'录音操作固定在安全区、保存失败重试和放弃确认',
    'WuMindCodeCanvasSheet':'安全区保存与自适应行号',
    'WuMindChatArtifactPreview':'未保存的源码关闭前确认，编辑和预览切换',
    'WuMindTurnCompleteFooterView':'详情支持大屏，路由耗时分行',
    'WuMindInChatConnectorsSheet':'连接框字号、布局与重复触发保护',
    'WuMindGlobalSearchSheet':'复用检索结果、键盘与空状态',
    'WuMindGitHubSheet':'令牌保存反馈、未保存保护和长路径',
    'PassPlanRowEditor':'核对与键盘保存，手动修改计划标题',
    'IncidentEditorSheet':'键盘保存、复用相似条目结果，图片存储失败保留表单',
    'WeeklyPlannerHomeCard':'直接进入原生部门工作台，停用旧记录和推送入口',
    'DepartmentPlannerView':'独立部门服务会话，按角色显示工时填报和现有工作模块',
    'DutyMissionLinks':'首页并列三维地球和成像分析，管理者保留问班表',
    'DutyGlobeView':'模拟与本机数据区分，查看星轨、日照和站点可见性',
    'DutyGlobeHelp':'查看输入字段与下载模拟数据',
    'DutyPlannerView':'推演未来一至七天的排班、过境及换班影响，支持本机查询和交接',
    'DutyDraftEditor':'按值班日编辑并在本机保存交接稿',
    'DepartmentToolsView':'按描述选模板，本机制作、登记、复用表单',
    'DepartmentToolComposer':'用中文或模板新建小应用',
    'DepartmentToolEditor':'编辑结构、截止日期及新版本',
    'DepartmentToolFieldEditor':'必填、单选、文本、日期及数字字段',
    'DepartmentToolDetail':'登记、回执、审批、统计、版本及导出',
    'DepartmentToolStats':'数字及单选题汇总',
    'DepartmentToolEntry':'按字段类型填写并校验',
    'DepartmentToolReview':'按回执审批并记录意见',
    'DepartmentToolReturn':'导入本版本的离线回执',
    'DepartmentToolPublication':'发布前核对字段和测试环境限制',
    'HoursBriefPreview':'本机生成不带姓名和工号的月末摘要',
    'HoursReminderMenu':'个人截止提醒，需系统通知权限',
    'HoursAdminUnlock':'重启后重新验证值班管理员身份',
    'DutyHoursView':'管理员授权通过后按本机账号和年月索引原表与任务',
    'HoursPreview':'核对本期原表、上期人员变化、截止时间和推荐范围',
    'HoursMemberSheet':'按成员查看出勤差异、项目、任职与本机核对，按提交版本退回',
    'HoursSummarySheet':'原表、状态、逐月汇总、离职和同步时间',
    'HoursDetail':'按月查看、其他月份、历史月份、人数筛选、差异复核与撤销、分享、退回、延期、封存、进度及原表回读复核',
    'HoursProjectSheet':'按姓名、工号或项目查表，核对离职、新增行、逐月天数和 Excel 预览',
    'SatOpsLoginForm':'账号登录、可信网络确认、首次改密和失败提示',
    'WeeklyPlannerView':'原生看板、工作、例会、历史和管理，按当前会话读写',
    'WeeklyWorkEditorSheet':'保存防连点，进度选项换行',
    'WeeklyGroupEditorSheet':'工具栏与键盘保存，防重复提交',
    'WeeklyMemberEditorSheet':'双保存、提交锁与成员多选反馈',
    'WeeklyMemberDetailSheet':'姓名与操作换行',
    'DutyChecklistView':'空清单允许添加本班待办',
    'TaskChecklistCard':'键盘避让与大字添加',
    'MemberSearchView':'扩大收藏和筛选触控区，支持收键盘',
    'MemberSearchSheet':'可收起键盘，复用成员搜索',
    'ProviderKeyView':'限制可读宽度，键盘保存，复用主题配色',
    'DeepSeekPlanKeyView':'统一表单与键盘保存',
    'WuMindSpatialProjectLibrarySheet':'空列表导入、可读宽度与删除索引保护',
    'WuMind3DTechRegistrySheet':'筛选按字号排版，扩大点击区',
    'WuMindSpatialTripoSheet':'凭据写入失败保留表单并报错',
    'WuMindMultiPlatformPublishSheet':'按实际平台区分提交与导出，变更重置确认，润色前确认',
    'WuMindDouyinAuthSheet':'凭据成对校验、失败反馈与恢复',
    'WuMindNewCharacterAssetSheet':'切换照片防旧结果覆盖，保存失败留在表单',
    'WuMindAdminSetupGuideSheet':'分环境核对、命令折叠、大字换行',
    'ImageStudioDiagnosticsSheet':'请求编号可复制，状态按字号换行',
    'WuMindShortDramaAPISheet':'内置与自有配置分开，失败提示',
    'WuMindShotDetailStudioSheet':'字幕显示与跟随分行，独立编辑、分句台词、声音撤回和显式保存',
    'WuMindClipThumbnail':'按可见区取帧，限制缓存与解码并发',
    'WuMindDramaTimelineView':'延迟加载与独立字幕预览、工程打包进度和防重复操作',
    'WorkspaceLauncherHomeView':'双入口与自适应布局',
    'WuMindWorkbenchView':'十项共用目录，恢复管理分组，游戏移到标题栏并支持搜索',
    'WuMindStudioHubView':'自适应工作台导航',
    'WuMindShortDramaView':'五步制作与媒体费用确认',
    'GroundStationRuleEditorView':'固定保存与错误定位',
    'WuMindPPTStudioView':'精简新建页，小窗口按高度调整生成操作，文稿信息自动换行',
    'WuMindSpatial3DStudioView':'视口与操作面板响应式布局',
    'WuMindWorkspaceView':'长对话与联网流程',
    'AILiveCallView':'语音服务改动，连接和中断待真机核验',
    'AIVideoToolView':'工具和生成区适配外观，媒体舞台保留暗底',
    'WuMindWorksView':'去除重复标题，宽屏并排搜索和操作，大字分行，筛选触控区调整',
    'WuMindWorkListCardView':'详情、重试、查询独立操作，查询期间禁止连点',
    'WuMindWorkbenchTaskQueueSectionView':'复用作品行，横向筛选',
    'WuMindProfileTabView':'账户换行，管理员入口受限并直达',
    'WuMindAdminBillingView':'保留原角色判断，数值完整显示',
    'WuMindAssetVaultView':'按选中版本重开 PPT 和 3D，角色补图分次保存并确认费用',
    'WuMindWalletSheet':'金额、兑换、套餐随字号换行和分栏',
    'AIImageToolView':'输入与工具区适配浅深色',
    'AIProviderListView':'共用工作台十项及统一路由',
    'WuMindVirtualStudioSheet':'适配浅深色',
    'SettingsView':'入口文案与状态换行',
    'AllFeaturesView':'按年统计、交接班与数传分组，搜索直接展示子项',
    'ShiftTypesView':'关键词换行',
    'GamesHomeView':'精简装饰标签，放大字体时改为纵向',
}
# Mixed sheets/forms have more than one title in the same Swift type.
CHANGES.update({
    'WeeklyDecisionsView':'按会议结论核对逐项提交，跳过已保存项并检查身份与快照',
    'WeeklyBriefLine':'摘要预览、姓名与链接初筛、本人核对后插入',
    'WeeklyMeetingTab':'已获授权的本周工作按项确认完成、延期或待协调',
    'CalendarView':'按当前月份准备 ICS 日历与分享范围',
    'SettingsView':'身份与同步摘要支持大字体，排班异常提示',
    'StatsHubView':'切换板块时清除旧导出状态',
    'GamesHomeView':'窄屏单列，iPad 双列入口',
    'WuMindWorkbenchView':'缩短工具行高、增加图标区与搜索空态',
    'WuMindProfileTabView':'账户分区标题和大字余额排版',
    'WhatsNewView':'2.0 功能速览',
    'WorkspaceLauncherHomeView':'双入口适配横屏，静态轨道与减少透明度',
    'TodayView':'保留异常与班次，按个人偏好收起更多卡片，去除重复周工作台',
    'WeeklyBriefView':'仅选授权事项，本机汇总、可编辑、脱敏确认、PPT 和 PDF',
    'CalendarShareRange':'所选月份默认范围、逐日预览、独立日历文件',
    'ScheduleReviewView':'逐日核对并重新验证变更',
    'HoursArchiveSheet':'加密归档，仅授权账号可读',
    'HoursReminderSheet':'催报名单预览与无人员信息分享',
    'WuMindSceneReferencePicker':'3D 视角选择和来源标注',
    'WuMindPPTSlideEditorSheet':'插入、预览与撤销场景配图',
    'WuMindWalletSheet':'已返回流水的逐笔查找与大字排版',
    'DayRosterView':'筛选与休假、排班人数分开',
    'BackupView':'导入前校验、范围预览、分版本切换',
    'WuMindWorksView':'从资产返回原分镜并核对视频任务',
    'DutyHoursView':'导出后变更、归档、催报和节流刷新',
    'WuMindWorkspaceView':'按账号恢复阅读位置并提示新消息',
})
CHANGES.update({
    'WuMindCompareTurnSheet':'展示对比的上下文范围与费用',
    'WuMindSharedMaterialsSheet':'移除前确认后续请求影响',
    'WuMindConversationOutlineSheet':'提问与模型检索、空态',
    'WuMindArchivedConversationsSheet':'对话隐私和动态字号',
    'AIHubMixConnectionSheet':'编辑区键盘收起',
    'WuMindAgentWorkspaceView':'列出步骤输入和来源',
    'DeepSeekTenderView':'本地草稿清除前核对',
    'TileRaceLobbyView':'多人新局确认和人数',
    'WuMindCameraControlSheet':'区分原生运镜和提示词',
    'WuMindCharacterEditorSheet':'角色编辑收起键盘',
    'WuMindLipSyncExtendSheet':'续写时长和未知价格提示',
    'WuMindNextEpisodeSheet':'续集编辑键盘操作',
    'WuMindShotModelPickerSheet':'选择模型可查找或处理无模型状态',
    'WuMindImportScriptSheet':'导入剧本时键盘操作',
    'WuMindMotionBrushSheet':'核对轨迹能力、清空确认',
    'WuMindSmartDirectorSheet':'比较单价与成片估价',
    'WuMindDramaSettingsSheet':'编剧通道和并行计费说明',
    'WuMindDramaSeriesManagerSheet':'分集进度及无历史状态',
    'WuMindNLDirectorConsoleSheet':'预览变更与联网授权',
    'WuMindCharacterLightboxSheet':'定妆照隐私、导入反馈',
    'WuMindScriptModelPickerSheet':'编剧选模键盘操作',
    'AICodeWorkToolsView':'草稿复制和素材大小',
    'AISpeechToolView':'文字计数和发送提示',
    'ExternalAccountProfileView':'复制编号、切换账号提示',
    'WuMindSettingsSheet':'键盘和大字选择器',
    'WuMindRechargeGuideSheet':'区分内置余额和个人消费',
    'WuMindModelHubSheet':'试跑前核对渠道和费用',
    'WuMindWorkDetailSheet':'找回原镜头和任务',
    'WuMindRegionEditSheet':'标注掩码适用能力',
    'WuMindWorkVersionCompareSheet':'避免重复对比同一版本',
    'DayEditor':'清空班次确认',
    'ManagerHomeView':'管理视图的布局调整',
    'MemberScheduleView':'排班覆盖区间和共同休息日',
    'SwapHelperView':'核对原记录及更改还班',
    'FairnessView':'周月范围和工作量',
    'WorkloadView':'月度全员与轮组成员明细、具体岗位和十五种分类排序',
    'WorkloadDetailView':'逐日核对节假日遥测日期和计入原因',
    'RotationMembersView':'粘贴名单去重预览',
    'PeopleProfilesView':'角色确认进度与推断说明',
    'PersonProfileView':'标明生效日期',
    'TodayLayoutView':'卡片顺序与读屏动作',
    'YearStatsView':'轮组和全员共用明细，标明节假日遥测并支持独立分类、岗位排序和逐日核对',
    'GroupAttendanceSection':'轮组明细、折叠与独立排序',
    'DutyWorkloadMemberRow':'同一份工作量结果展示各类天数，点入日明细',
    'DutyWorkloadSortBar':'按类别或具体岗位升降序',
    'MultiYearStatsView':'跨年选择器自适应',
    'PassPlanView':'数传选项自适应',
    'ImportView':'导入失败保留当前内容',
    'WorkloadRulesView':'规则生效范围及历史分段',
    'YearSummaryView':'年报生成进度和重试',
    'SwapLedgerView':'关联换班记录结清与撤回',
    'AddSwapView':'记账预览与本人同名检查',
    'SchedulePatternsView':'排班模式选择器自适应',
    'RosterPreviewView':'预演只看相关日期',
    'DataCheckView':'缺失数据及同步操作',
    'WeekRosterView':'岗位筛选人数、空态恢复',
    'HolidaysView':'节假日导入预览',
    'AutomationGuideView':'结果统计和无记录状态',
    'HolidayDutyView':'按年统计与假日缺失提示',
    'RulesExplainView':'规则搜索空态',
    'LeavePlannerView':'休假范围上限提示',
    'GroupNotesView':'组别识别和更新预览',
    'GroupNotesHistoryView':'历史筛选计数与重置',
    'RoleView':'验证防连点与隐私',
    'PassPlanOperatorsView':'站名归属试查',
    'DutyBurdenView':'人员筛选恢复及人数',
    'DutyBurdenDetailView':'按值班日核查计算依据',
    'DutyBurdenUpcomingView':'未来七天已发布覆盖',
    'WuMindAdminPaymentsPage':'搜索单价与公告输入',
    'WuMindAdminPricingPage':'试跑计费、清空选择',
    'WuMindAdminUsersPage':'分批加载失败重试与隐私',
    'WuMindAdminUserDetailPage':'账单选择器自适应',
    'WuMindAdminGatewayDiagnosticsPage':'诊断地址核对和键盘操作',
    'ExternalAuthView':'登录方式自适应',
    'WuMindCustomizationsSheet':'个性化选项和键盘',
    'WuMindQuickSkillEditorSheet':'技能编辑键盘操作',
    'WuMindSchedulesSheet':'云端配置和试跑费用',
    'WuMindScheduleEditorSheet':'计划编辑选项自适应',
    'WhoAmIView':'姓名检索和无匹配恢复',
    'APIFieldsView':'示例字段脱敏提示',
    'VoicePickerView':'声音检索及未安装状态',
    'SiteCodeResultsView':'区分脚本缺失与无匹配',
    'ShiftTypeEditor':'班次原文试匹配',
    'WuMindSyncSheet':'同步编辑键盘收起',
    'WuMindProjectsSheet':'编辑与删除项目确认',
    'WuMindProjectEditorSheet':'项目编辑键盘操作',
    'DutyForecastView':'区分已排与预测',
    'RestTrendView':'逐次记录与当前余额',
    'RosterLogView':'变更范围和显示上限',
    'TeamChangesView':'姓名拼音和岗位检索',
    'WorkLogView':'分享范围确认与防误弃',
    'WorkLogDetailView':'键盘下一项与收起',
    'IncidentKnowledgeView':'区分无故障和无搜索结果',
    'SiteNoticesView':'未读公告筛选和空态',
    'DiagnosticsView':'优先列出待处理问题',
    'NoteSheet':'放弃未保存记录确认',
    'HoursShareSheet':'群链接与海报分享状态',
    'WeeklyWorkLogImportSheet':'导入选择器自适应',
    'WeeklyHistoryAndLogsView':'按月、负责人、关键词筛选和导出',
    'WeeklyAdminView':'成员搜索与审批布局',
    'GomokuHomeView':'模式选择器自适应',
    'GomokuRoomScreen':'对局准备与认输核对',
    'GomokuTurnScreen':'逐格预选与发送状态',
    'PassPlanSheet':'数传预览标题支持大字',
    'WuMindAdminManualCreditConfirmSheet':'金额核对与隐私',
    'WuMindAdminModelCatalogSheet':'管理目录收键盘和隐私',
    'WuMindAdminUserDirectorySheet':'用户目录收键盘和隐私',
    'WuMindShotReshootSheet':'重拍详情隐私和面板操作',
    'DutyHandoffView':'按事实汇总异常及待办，受保护的留痕不进入交接',
    'WeeklyPlannerHomeCard':'当前工作周和待办摘要',
    'WeeklyWorkEditorSheet':'新建聚焦标题、原选周恢复与工期核对',
    'WeeklyGroupEditorSheet':'名称重复核对',
    'WeeklyMemberDetailSheet':'按工作、周次与例会备注查找',
    'WeeklyMemberEditorSheet':'角色和分组调整前后对比',
    'SettingsView':'身份、同步、锁屏详情开关与异常提示',
    'HoursMemberSheet':'按月对比原表、差额和提交版本',
    'HoursSummarySheet':'核对导出后变更和清理时间',
    'HoursProjectSheet':'按月份过滤有出勤项目并显示小计',
    'HoursAdminUnlock':'核验失败聚焦、后台清空密码',
})
CHANGES.update({
    'WuMindShortDramaAPISheet':'官方单 Key 与 AK、SK 分开保存，避免空白误删。使用前明确切换',
    'WuMindShotModelPickerSheet':'查看官方与中转的实际模型，搜索、展示不可用原因和费用来源',
    'WuMindShortDramaView':'自有和内置通道分开，分镜拍摄与重试确认，官方可灵按原任务续查',
    'SiteView':'新值班网址、来源校验与站内登录',
    'WebLoginView':'登录新站时不转交旧站凭据，保留自定义站点',
    'OnboardingView':'新用户使用新版值班网址',
    'DesktopNotesBrowser':'保留新版站点的 duty 子路径',
})
LABELS = {
    'WeeklyBriefView':'制作周报与 PPT','WeeklyBriefLine':'预览可插入的摘要','WeeklyDecisionsView':'记录例会结论',
    'CalendarShareRange':'导出排班','ScheduleReviewView':'核对改班','HoursReminderSheet':'提醒同事',
    'HoursArchiveSheet':'加密工时归档','WuMindSceneReferencePicker':'选择 3D 视角',
    'HoursAdminUnlock':'验证管理员', 'HoursMemberSheet':'成员填报','HoursSummarySheet':'汇总与原表',
    'HoursProjectSheet':'填报表和个人项目明细','DutyHoursView':'工时填报','HoursPreview':'核对填报任务','HoursDetail':'填报进度与汇总',
    'DepartmentPlannerView':'部门周工作台', 'WeeklyPlannerView':'工作台原生看板',
    'WeeklyPlannerHomeCard':'部门周工作台卡片', 'SatOpsLoginForm':'部门账号登录与改密',
    'WorkspaceLauncherHomeView':'工作区首页', 'WuMindWorkspaceView':'聊天', 'WuMindProfileTabView':'我的',
    'WuMindAssetVaultView':'资产', 'WuMindStudioHubView':'工作台', 'WuMindWorkbenchView':'全部工具与任务',
    'WuMindWorksView':'作品库', 'WuMindWorkDetailSheet':'作品详情', 'SettingsView':'设置',
    'WuMindSettingsSheet':'Yong 设置', 'WuMindWalletSheet':'Yong 钱包', 'WuMindAdminUserDetailPage':'用户详情',
    'AICodeWorkToolsView':'编程与办公', 'WuMindShortDramaView':'短剧', 'TodayView':'今天',
    'GroundStationRuleEditorView':'添加或编辑地面站', 'ShiftTypeEditor':'编辑班次',
    'WuMindWorkbenchTaskQueueSectionView':'工作台任务', 'WuMindWorkListCardView':'作品行',
}
EXTRA_ROUTES = [
    ('账号与数据','值班 → 设置 → 账号与数据','YongIdentityView'),
    ('微信试填汇总','Testing → 值班 → 部门周工作台 → 工时填报 → 打开微信试填汇总', 'HoursProjectSheet'),
    ('导出模拟 Excel','Testing → 值班 → 部门周工作台 → 工时填报 → 打开微信试填汇总 → 导出模拟 Excel', 'HoursProjectSheet'),
    ('分享试填链接','Testing → 值班 → 部门周工作台 → 工时填报 → 打开微信试填汇总 → 分享试填链接', 'HoursProjectSheet'),
    ('部门周工作台','值班 → 今天 → 周工作台快捷按钮', 'DepartmentPlannerView'),
    ('部门周工作台','值班 → 管理者 → 周工作台', 'DepartmentPlannerView'),
    ('部门周工作台','值班 → 全部功能 → 部门周工作台', 'DepartmentPlannerView'),
    ('部门周工作台','值班 → 工作留痕 → 详情 → 转为本周周报 → 部门周工作台', 'DepartmentPlannerView'),
    ('部门周工作台','值班 → 部门工作台通知', 'DepartmentPlannerView'),
    ('小游戏','值班 → 今天 → 日期旁的游戏', 'GamesHomeView'),
    ('小游戏','WuMind → 工作台 → 搜索游戏或游戏名', 'GamesHomeView'),
    ('小游戏','首页 → 长按 WuMind → 游戏', 'GamesHomeView'),
    ('小游戏','值班 → 全部功能 → 小游戏', 'GamesHomeView'),
    ('小游戏','外部账户 → 游戏', 'GamesHomeView'),
    ('管理员后台','WuMind → 我的 → 管理员后台', 'WuMindProfileTabView'),
    ('外部账户','WuMind → 我的（外部账户）', 'ExternalAccountProfileView'),
    ('网页','WuMind → 工作台 → 网页 → 编程', 'AICodeWorkToolsView'),
    ('编程','WuMind → 工作台 → 编程', 'AICodeWorkToolsView'),
    ('办公','WuMind → 工作台 → 文档', 'AICodeWorkToolsView'),
    ('地面站与运营商','值班 → 全部功能 → 发数传计划 → 地面站与运营商', 'PassPlanOperatorsView'),
]
# Hide string and comment bodies while preserving offsets for source links. Interpolation
# is ignored deliberately. Embedded SwiftUI call sites inside strings must not become routes.
LEX = re.compile(r'//[^\n]*|/\*.*?\*/|#*""".*?"""#*|#*"(?:\\.|[^"\n\\])*"#*', re.S)
VIEW = re.compile(r'\b(?:struct|class)\s+(\w+)(?:\s*<[^{}\n]*>)?\s*:\s*[^{}\n]*?\b(View|ViewModifier|UIViewControllerRepresentable|UIViewRepresentable|App|Scene)\b[^{}\n]*\{')
OPEN = re.compile(r'(?<!\w)(' + '|'.join(KINDS) + r')\s*(?=[({])')
CALL = re.compile(r'\b([A-Z]\w*)\s*(?:<[^>\n]*>)?\s*[(\{]')
TITLE = re.compile(r'\.navigationTitle\s*\(\s*"([^"\n]{1,48})"')

def clean_text(text):
    val = re.sub(r'\\\([^)]*\)', '…', text).strip()
    return re.sub(r'\s+', ' ', val)[:54]

CHANGES.update({
    'YongIdentityView':'核验现有登录、部门审批和收表权限。仅允许验证后连接本机已有凭据',
    'DutyCityWeather':'选择城市后才联网，按半小时缓存，不申请定位',
    'DutyStationOverview':'手动录入本机位置，主动打开地图，坐标不随规则复制',
    'DutyForecastView':'加载和列表分开显示。大字下分行显示预计日期，详情自动隐藏底栏',
    'DutyTrendPanel':'按月或季度比较两位成员，未发布月份留空',
    'TodayView':'同步状态、交接倒计时及可排序的常用入口',
    'CalendarView':'月、周和时间轴切换，保留班次与日期入口',
    'HoursHistoryOverview':'全年月历、历史进度和按月导入',
    'HoursPreview':'匹配目标月份，核对工时与跨月人员和项目变动',
    'HoursMonthStrip':'任务月份切换和历史回看',
    'WuMindSyncSheet':'完整导出、合并前核对账号和容量、配对前确认',
    'WuMindTranscriptView':'超长对话按需加载，保留目录定位与上次阅读位置',
    'WuMindShortDramaView':'配置对应服务商、费用提示和逐镜头查询原任务',
    'WuMindPPTStudioView':'本地模板、编辑表格与导出淡入效果',
    'WuMindSpatial3DStudioView':'三种航天场景预设与三维模型导出',
    'AILiveCallView':'通话音频设备切换',
    'DiagnosticsView':'仅复制检查项和结果，剪贴板限时保留',
})

ROUTES.update({'DutyExecutionView': '值班 → 今天 → 数传执行',
 'DutyExecutionEditor': '值班 → 今天 → 数传执行 → 选择一行',
 'DutyReportCenterView': '值班 → 统计 → 工作档案',
 'DutyReportGrid': '值班 → 统计 → 工作档案 → 全员',
 'DutyReportEditor': '值班 → 统计 → 工作档案 → 生成报告',
 'DutyDeviceView': '值班 → 设置 → 跨设备清单',
 'DutySecureExport': '值班 → 设置 → 跨设备清单或备份与恢复 → 加密导出',
 'DutySecureOpen': '值班 → 设置 → 跨设备清单或备份与恢复 → 选择加密文件',
 'WeeklyPlannerBoardView': '值班 → 部门周工作台 → 看板或更多 → 部门任务',
 'WeeklyBoardDraftView': '值班 → 部门周工作台 → 部门任务 → 拟稿',
 'DepartmentToolProgressSetup': '值班 → 部门周工作台 → 部门小应用 → 新建任务进度演练',
 'DepartmentToolProgressView': '值班 → 部门周工作台 → 部门小应用 → 演练表 → 演练进度'})
STATES.update({'DutyExecutionView': ['未登录或演示', '无当前批次', '需核对', '当前计划', '本机记录异常'],
 'DutyReportCenterView': ['周报', '月报', '年报', '未发布日期', '个人和全员', '权限受限'],
 'DutyReportEditor': ['导出', '放弃修改'],
 'DutyDeviceView': ['不具备个人身份', '加密清单', '差异确认', '冲突拒绝'],
 'WeeklyPlannerBoardView': ['进度', '负责人', '日程', '周和月']})
CHANGES.update({'TodayView': '把有效计划、排班来源、交班和记录入口按操作分层，缺失不报零',
 'CalendarView': '已知日期覆盖与节假日遥测，可点日期定位',
 'StatsHubView': '工作档案直达，保留统计分类和导出',
 'DayRosterView': '周内快速跳转，保留岗位与人员筛选',
 'SettingsView': '身份、同步、备份和跨设备清单入口',
 'BackupView': '加密导出、试读、恢复前二次核对本机数据',
 'AllFeaturesView': '可按功能、姓名、日期、岗位和自建事项查找',
 'MemberSearchView': '原有成员筛选及本机清单和岗位联查',
 'TaskChecklistCard': '标注组别说明和本班自建来源',
 'PeopleProfilesView': '拼音搜索及只看待确认人员',
 'SwapLedgerView': '按人或日期检索，欠班操作随字号换行',
 'WorkLogView': '筛选有未完事项的存档日期',
 'IncidentKnowledgeView': '类别与状态组合筛选，标明手动来源',
 'WeeklyPlannerView': '部门任务、进度、范围切换和按权限操作',
 'PassPlanView': '按来源绑定本机执行批次，历史回看不延长时效',
 'DutyExecutionView': '有效批次、核对项、逐条登记和交接',
 'DutyExecutionEditor': '按计划行手动登记和撤回',
 'DutyReportCenterView': '本机已发布班表、上期对照和归档',
 'DutyReportGrid': '同口径对比及每日证据',
 'DutyReportEditor': '核对与导出 Word、Excel、PPT',
 'DutyDeviceView': '仅按勾选合并本人的自建事项',
 'DutySecureExport': '恢复码与密文分离，先校验再保存',
 'DutySecureOpen': '解密后再核对，失败保留本机内容',
 'WeeklyPlannerBoardView': '按权限查看任务、负责人、时间和进度',
 'WeeklyBoardDraftView': '生成可核对的本地草稿',
 'DepartmentToolProgressSetup': '仅编号与预设选项，不向体验环境传真实业务数据',
 'DepartmentToolProgressView': '区分待审批与已采纳结果'})
LABELS.update({'DutyExecutionView': '数传执行',
 'DutyExecutionEditor': '执行记录',
 'DutyReportCenterView': '工作档案',
 'DutyReportGrid': '成员对比',
 'DutyReportEditor': '编辑报告',
 'DutyDeviceView': '跨设备清单',
 'DutySecureExport': '安全导出',
 'DutySecureOpen': '核对文件',
 'WeeklyPlannerBoardView': '部门任务',
 'WeeklyBoardDraftView': '核对草稿',
 'DepartmentToolProgressSetup': '任务进度演练',
 'DepartmentToolProgressView': '演练进度'})


CHANGES.update({'DutyLocalMatches':'可按姓名、已有日期、当日岗位以及未上锁的自建事项核对',
                'PositionEditor':'经纬度输入切换、键盘收起和独立保存'})
LABELS.update({'DutyLocalMatches':'本机查询结果','PositionEditor':'编辑位置'})


LABELS.update({
    'RootDutyWorkspaceView':'值班工作区', 'DayEditor':'当日排班与备注', 'ManagerHomeView':'管理者首页',
    'MemberSearchSheet':'成员搜索面板', 'DutyDraftEditor':'交接稿编辑', 'FairnessView':'工作量均衡',
    'MemberScheduleView':'成员排班', 'WorkloadView':'工作量统计', 'DutyHandoffView':'交接班报告',
    'PersonProfileView':'个人档案', 'DutyTrendPanel':'趋势对比', 'PassPlanRowEditor':'编辑计划行',
    'WorkloadDetailView':'逐日工作量明细', 'DutyBurdenDetailView':'值班负担明细',
    'RootSheetContentView':'通知与快捷操作', 'DutyForecastView':'遥测轮转雷达', 'RestTrendView':'待休账本',
    'RosterLogView':'排班变动历史', 'SiteWebContent':'值班网站', 'WorkLogDetailView':'留痕详情',
    'IncidentEditorSheet':'故障登记与编辑', 'HoursShareSheet':'工时系统分享面板',
    'WeeklyGroupEditorSheet':'部门分组编辑', 'WeeklyMemberDetailSheet':'部门成员详情',
    'DepartmentToolEntry':'登记内容', 'DepartmentToolEditor':'编辑部门小应用',
})


ROUTES['DutyMonitorView'] = '值班 → 设置 → 提醒与日历 → 遥测异常提醒'
STATES['DutyMonitorView'] = ['未接入', '无权限', '本次授权', '读取中', '异常与恢复', '断开']
CHANGES['DutyMonitorView'] = '预留部门前台只读监控，默认断开，授权后可按级别汇总播报'


for name, title, change in [
    ("DutyOrbitPicker", "卫星与轨道", "地图与计算独立选星，按系列、收藏、分组选择"),
    ("DutyOrbitTimeline", "轨道时间轴", "正反向播放、逐时刻与当前过境回放"),
    ("DutyWorldTime", "轨道时间轴 → 调整时间", "毫秒 UTC、区间内升交点与过境峰值"),
    ("DutyWorldHUD", "地球 → 当前星位", "方向、地影与地速，未知分量保留缺失"),
    ("DutyWorldFinder", "视角与图层 → 相机", "几何预览与载荷参数提示"),
    ("DutyWorldMovieView", "成像回放 → 导出视频", "本机静音轨迹片段与缺口保护"),
    ("DutyWorldTerrainControls", "视角与图层 → 本机地形", "高程网格与范围"),
    ("DutyWorldRelief", "本机地形 → 三维地形", "高程网格局部显示"),
    ("DutyDynamicsButton", "初始状态 → 外力参数", "本机导入日月、光压和阻力参数"),
    ("DutyDynamicsFormat", "外力参数 → 格式", "坐标系、时序和必需字段说明"),
    ("DutySTKBatchView", "精度中心或成像分析 → 批量对账", "多星多目标多份报告按列匹配，歧义需确认"),
    ("DutyAuditPair", "批量对账 → 对象", "卫星、目标与侧摆方向对应"),
    ("BatchSiteEditor", "批量对账 → 增加地面点", "手填 WGS84 坐标"),
    ("DutySTKBatchResult", "批量对账 → 批次结果", "逐对象、超差、缺口和导出"),
    ("DutySTKTraceView", "对账结果 → 残差", "地固分量、轨道方向、按圈或时段分析"),
    ("DutyAuditMapLink", "对账结果 → 逐行核对或误差趋势", "按本机时刻定位"),
    ("DutyAuditMap", "逐行核对或误差趋势 → 在地球定位此行", "本机与参考时刻、二维和三维地图及匹配的成像指向"),
    ("DutyAuditArchiveView", "批量对账或卫星档案 → 历史", "账户隔离、主动保存脱敏汇总和删除"),
    ("DutyJilinHeader", "吉林一号星座中心 → 概览", "星下点与估计轨道组"),
    ("DutyEphemerisChangeLink", "吉林一号星座中心或单星档案", "选择新旧星历对比"),
    ("DutyEphemerisChangeView", "吉林一号星座中心 → 新旧星历对比", "多星相对变化、过境与成像窗口、导出"),
    ("DutyEphemerisChangeResult", "新旧星历对比 → 结果", "逐星变化、数据缺口与导出"),
    ("DutyEphemerisChangeDetail", "新旧星历对比 → 结果 → 卫星", "历元、径向、沿轨、法向与窗口变化"),
    ("DutyEphemerisChangeTrend", "新旧星历对比 → 卫星 → 位置差", "按 UTC 查看两期传播的相对差值"),
    ("DutyEphemerisChangeRows", "星历对比或分析快照 → 窗口变化", "窗口时差、增减、拆合、截断与待核对项"),
    ("DutyStudyView", "成像分析 → 分析记录", "按账号保存与删除本机快照"),
    ("DutyStudyDetail", "成像分析 → 分析记录 → 快照", "条件还原、卫星采样指纹及窗口对比"),
    ("DutyExposureTimeline", "成像几何 → 约束时间轴", "角度、照明、载荷、地形、指向与可选预报"),
    ("DutyOpportunityPreview", "成像机会 → 对比 → 地图", "双景切换、地面目标与星下点轨迹"),
    ("DutyJilinFilterBar", "吉林一号星座中心 → 筛选", "系列、轨道组、可用性、排序"),
    ("DutyJilinProfile", "吉林一号星座中心 → 卫星档案", "星间位置、最近过境、历史根数与已存对账"),
    ("DutyJilinHeatmap", "吉林一号星座中心 → 全球覆盖与重访", "离轴阈值、网格采样与导出"),
    ("ImagingPinCompass", "成像分析 → 目标方位", "几何方向与角度"),
    ("ImagingEvidence", "成像分析 → 成像几何 → 数据核验", "地形与姿态核验状态"),
    ("ImagingTerrainSection", "成像分析 → 地形剖面", "视线高度与地形采样"),
    ("ImagingAttitudeImport", "成像分析 → 载荷与指向 → 导入姿态", "本机光轴或四元数采样"),
    ("DutyOrbitLayerSheet", "视角与图层", "相机、经纬网、晨昏线、站点和成像区域"),
    ("DutyOrbitSurveyTools", "地图测量", "量距、方位、闭合面积和区域成像入口"),
    ("DutyOrbitReplayControls", "成像分析 → 时刻回放", "联动播放、逐时刻角度与投影"),
    ("DutyPrecisionCenter", "精度中心", "检查数据质量、缺口、坐标与传播方法，模拟轨道禁用对账"),
    ("DutyPrecisionButton", "轨道数据与站点 → 地球定向", "按需载入本地 IERS 数据，核对覆盖时间"),
    ("DutyPrecisionGravityButton", "六根数或状态向量 → 重力模型", "导入本地静态重力场系数"),
    ("DutyPrecisionDetails", "轨道质量 → 计算依据", "核对模型和未使用的外力"),
    ("DutyTrackHealth", "精度中心 → 轨道质量", "采样间隔与状态分量"),
    ("DutyAuditDesk", "精度中心 → STK 对账或轨道对比", "本机读取单对象报告和参照星历，核对方向与时段"),
    ("DutyAuditSummary", "精度中心 → 对账结果", "漏报、多报、超差、逐行残差、分项统计与报告"),
    ("DutyOrbitExport", "精度中心 → 导出星历", "按本机采样导出地固系 CSV 或 OEM"),
    ("DutyImagingSensorEditor", "成像分析 → 载荷与指向", "共用与分星参数、推扫与采样估算"),
    ("InstrumentValues", "成像分析 → 载荷与指向 → 传感器", "填写可用参数，未填写的保持未知"),
    ("ImagingRegionSummary", "成像分析 → 结果 → 区域覆盖", "联合覆盖、重复区域及各窗口贡献"),
    ("DutyReportExport", "成像分析 → 导出全部", "报告、明细和地图图层，仅用户主动保存"),
    ("DutyImagingAuditButton", "成像分析 → 成像窗口对账", "按卫星与目标比对窗口、时刻和角度"),
    ("DutyWeatherGridView", "成像分析 → 云量 → 区域与条带气象", "按边界筛选本地格点，独立标明时次和来源"),
    ("DutyImagingView", "成像分析", "选星和设置几何条件，今天也可直达"),
    ("DutyImagingFleet", "成像分析 → 选星", "设置参与计算的卫星"),
    ("DutyImagingTargets", "成像分析 → 目标", "多点和区域、CSV、GeoJSON、KML、KMZ 与手动录入"),
    ("DutyImagingResults", "成像分析 → 结果", "连续窗口、筛选、重访和联合覆盖估计"),
    ("DutyImagingDetail", "成像分析 → 成像几何", "左右侧摆、离轴、太阳角、斜距、云量和时间回放"),
    ("DutySkyView", "天空视图", "真北方位、仰角、门限、24 小时过境与峰值回看"),
    ("DutyGlobePlaces", "查找地名", "离线地名查询，主动选择后使用 Apple 地图检索"),
    ("DutyCloudCoverPanel", "点位云量", "仅测试环境，经同意按近似点位获取模型云量"),
    ("DutyOrbitCatalog", "吉林一号星座中心与两行根数", "主备公开目录、历史快照、两行码和 OMM、本机缓存、SGP4 预报"),
    ("DutyOrbitElements", "手输六根数", "六根数或惯性系位置速度、UTC 历元、参考系及传播方式"),
    ("DutyGlobeSearch", "双向过境查询", "卫星查点和点位查星，设置高度、时段与最低仰角"),
    ("DutyGlobeMap", "实景地图", "同意后加载 Apple 地图，长按选点、星下点跟随和一公里视图"),
    ("DutyOrbitSamples", "星下点轨迹", "采样经纬度、星高和跳转"),
    ("DutyOrbitResults", "过境窗口", "可见范围和截断提示，按时间、仰角和峰值斜距排序回看"),
    ("DutyOrbitPaste", "粘贴星历", "限本机按 CSV 或地固系 OEM 格式读取")
]:
    ROUTES[name] = "值班 → 今天 → 三维地球 → " + title
    LABELS[name] = title
    CHANGES[name] = change
STATES["DutyGlobeView"] += ["双向查询", "地球选点", "地图授权", "卫星影像", "地固系 OEM", "结果回看", "全屏", "NOAA 红外观测", "地图分级地名", "吉林一号", "手输六根数"]
CHANGES["DutyGlobeView"] = "三维、二维与实景共用图层，跟飞与俯视、测量、成像回看和精度中心"
ROUTES["DutyPushView"] = "值班 → 设置 → 提醒与日历 → 后台异常推送"
CHANGES["DutyPushView"] = "仅测试包，独立短期授权，默认未接入"
STATES["DutyPushView"] = ["无权限", "登记与撤销", "过期", "未接入"]
CHANGES["DutyGlobeHelp"] = "补充地固系星历、过境约束和实景地图隐私说明"


for name, path, detail in [
    ("DutyOperationsCard", "今天 → 运行监控", "五类异常，未接入时折叠模拟内容，授权后仅显示本班真实快照，实网未验收"),
    ("OperationsSheet", "今天 → 运行监控 → 全部圈次", "按圈次、上注批次和设备查看，授权失效隐藏"),
    ("OperationsRecords", "今天 → 运行监控 → 五类异常 → 详情", "支持查站、查星、查设备和独立告警，点关联圈次查看本圈记录"),
    ("DutyPassCoverageSection", "今天 → 数传执行 → 过境提醒", "核对本机待发通知，区分未确认、旧条目和候补"),
    ("DutyShiftReviewView", "统计 → 更多 → 整班复盘", "本人已发布遥测班回看，按账号隔离"),
    ("DutyReviewDashboard", "统计 → 整班复盘 → 时间轴", "切换时刻、版本、执行结果与交接稿"),
    ("DutyOrbitAuditView", "今天 → 三维地球 → 整批核对过境窗口", "本机局部核对窗口，不回写计划或首页"),
    ("DutyOrbitAuditDetail", "今天 → 三维地球 → 圈次核对 → 详情", "对齐计划和几何时间段，跳转回看"),
    ("DutyOrbitAuditEditor", "今天 → 三维地球 → 圈次核对 → 站点设置", "手选别名和分方位遮挡角"),
    ("DutyOrbitRail", "今天 → 三维地球 → iPad 横屏", "宽屏切换卫星和上次查询的过境窗口"),
    ("DutyPointInspector", "今天 → 三维地球 → iPad 横屏 → 选点", "联动仰角和斜距"),
]:
    ROUTES[name] = "值班 → " + path
    CHANGES[name] = detail
    LABELS[name] = path.split(" → ")[-1]
STATES["DutyMonitorView"] += ["近期事件 v1", "本班快照 v2", "来源过期", "授权撤销"]
STATES["DutyGlobeView"] += ["多星多站", "整班复盘时刻", "底图重试", "过境云量", "常用地点"]
CHANGES["DutyCloudCoverPanel"] = "获准测试按同一点位比对多个未来窗口的整点云量，未覆盖显示未知"
CHANGES["TodayView"] = "不读手动数传计划，五类异常常驻，模拟和单位数据分离"

def inventory():
    # project.yml excludes Duel*.swift from ShiftReminder (BladeRift target).
    files = [ROOT / 'App/ShiftApp.swift']
    files.extend(f for f in sorted((ROOT / 'App/Views').rglob('*.swift')) if not f.name.startswith('Duel'))
    files += [ROOT / f'App/Services/{name}.swift' for name in ['WorkBuddyPlannerClient', 'WuMindThumbnailCache']]
    defs, overlays, graph, rows = {}, [], collections.defaultdict(list), []
    captures, feature_roles = [], {}
    for f in files:
        raw = f.read_text()
        masked = LEX.sub(lambda m: ' ' * len(m.group()), raw)
        lines = [m.start() for m in re.finditer('\n', raw)]
        stack, pairs = [], {}
        for match in re.finditer('[(){}]',masked):
            if match.group() in '({':
                stack.append(match.start())
            elif stack:
                pairs[stack.pop()] = match.start()
        defs_in_file = [(m.start(),pairs.get(m.end()-1,len(raw)),m[1],m[2]) for m in VIEW.finditer(masked)]
        def source(at):
            return f'{f.name}:{bisect.bisect_left(lines,at)+1}'
        def parent(at):
            return next((name for a,b,name,_ in reversed(defs_in_file) if a < at < b), f.stem)
        if f.name == 'ShiftApp.swift':
            start = raw.index('static func view(_ name: String)')
            for case in re.finditer(r'case ((?:"\w+"(?:, )?)+):\s*(?:NavigationStack \{ )?(\w+)\(', raw[start:]):
                for arg in re.findall(r'"(\w+)"',case[1]):
                    captures.append((arg,case[2],source(start+case.start())))
        for lo,hi,name,kind in defs_in_file:
            body = raw[lo:hi]
            title = TITLE.search(body)
            defs[name] = (LABELS.get(name, clean_text(title[1]) if title and '\\(' not in title[1] else name),
                          source(lo), kind, masked[lo:hi])
            for call in CALL.finditer(masked,lo,hi):
                if call[1] != name:
                    graph[name].append(call[1])
        for m in OPEN.finditer(masked):
            kind, part = m[1], m.end()
            if kind[0].islower() and kind != 'feature' and masked[m.start()-1] != '.':
                continue
            if kind == 'feature' and (f.name != 'AllFeaturesView.swift' or 'func ' in raw[max(0,m.start()-6):m.start()]):
                continue
            end = pairs.get(part,part)
            body_at = re.match(r'\s*\{',masked[end+1:]) if masked[part]=='(' else None
            if body_at:
                end=pairs.get(end+body_at.end(),end)
            expr = raw[part:end+1]
            if kind == 'feature':
                role = re.search(r'access: \.(\w+)',expr)
                if role:
                    feature_roles[source(m.start())] = role[1]
            label = re.search(r'(?:^\(\s*|(?:Label|Text|Button)\(\s*)"([^"\n]{1,52})"',expr)
            binding = re.search(r'\$(\w+)',expr)
            view = next((c[1] for c in CALL.finditer(masked,part,end) if c[1].endswith(('View','Sheet','Editor'))),None)
            if kind in ('sheet', 'fullScreenCover', 'popover', 'navigationDestination', 'NavigationLink'):
                title = LABELS.get(view,view) or (binding[1] if binding else None) or (clean_text(label[1]) if label else KINDS[kind])
            else:
                title = (clean_text(label[1]) if label else None) or view or (binding[1] if binding else KINDS[kind])
            # Value-based navigation links keep their destination outside the card.
            if kind == 'NavigationLink' and re.match(r'\(value: (?:DutyMission|TodayMetric)Route\.', expr):
                if expr.startswith(('(value: DutyMissionRoute.imaging)', '(value: DutyMissionRoute.globe)')):
                    view = 'DutyGlobeView'
                caption = re.search(r'(?:entry\(|label: )"([^"]+)"', expr)
                if caption:
                    title = caption[1]
            if kind == 'navigationDestination' and expr.startswith('(for: DutyMissionRoute.'):
                title = '值班任务入口'
            if kind == 'navigationDestination' and expr.startswith('(for: TodayMetricRoute.'):
                title = '本月数字与遥测雷达'
            if parent(m.start()) in ('DutyHoursView','HoursDetail'):
                for key,caption in [('desk.preview','核对填报任务'),('desk.breakdown','项目明细'),('desk.share','系统分享'),
                                    ('$pickingTrial','打开微信试填汇总（仅 Testing）'),('$picking','导入上级原表'),
                                    ('$extending','延长截止时间'),('decision?.rawValue','确认任务操作')]:
                    if key in expr:
                        title=caption
                        break
            if parent(m.start()) == 'HoursDetail' and kind == 'Menu':
                if 'Filter.allCases' in expr:
                    title = '筛选名单'
                elif 'desk.showTable' in expr:
                    title = '管理工时任务'
            overlays.append((parent(m.start()),KINDS[kind],title,source(m.start())))
    paths = {k:v for k,v in ROUTES.items() if k in defs}
    q = collections.deque(paths)
    while q:
        u=q.popleft()
        for name in graph[u]:
            if name in defs and name not in paths:
                paths[name]=paths[u]+' → '+defs[name][0]
                q.append(name)
    def add(name,kind,title,src,path,change):
        body = defs.get(name,('','','',''))[-1]
        flags = []
        if re.search(r'\b(isExternalRestricted|externalTab|externalTabs)\b',body): flags.append('内外部角色分支')
        if re.search(r'\b(?:isAdmin\w*|manager|canManage\w*|adminToken)\b',body): flags.append('管理权限分支')
        if re.search(r'\b(?:isLoggedIn|isSignedIn|hasSession|managedSessionToken)\b',body): flags.append('登录分支')
        if '.preferredColorScheme(' in body: flags.append('指定主题')
        if name.startswith('WuMindAdmin') or title in ('管理员后台','管理员工具'): flags.append('管理员')
        if name.startswith('DepartmentTool') or name in ('HoursReminderMenu','HoursBriefPreview'):
            flags.append('内部值班管理员登录且部门批准，演示禁用')
        if name in ('HoursAdminUnlock','HoursHistoryOverview','HoursMonthStrip','DutyHoursView','HoursPreview','HoursDetail','HoursMemberSheet','HoursSummarySheet','HoursProjectSheet','HoursReminderSheet','HoursArchiveSheet'): flags.append('值班管理员及已批准部门账号，读取本人任务需服务授权')
        if 'WeeklyPermissions' in body: flags.append('部门权限分支')
        if src in feature_roles: flags.append('管理员' if feature_roles[src]=='admin' else '管理者及以上')
        if kind=='深链' and not path.startswith('shiftreminder://wumind/'): flags.append('内部身份')
        if kind=='演示启动': flags.append('仅演示参数')
        rows.append([title,kind,path, '、'.join(flags) or '继承入口条件',change,'静态登记，未上机验收',name,src])
    for name,(title,source,kind,body) in defs.items():
        path=paths.get(name,'待核对父入口 → '+name)
        page='页面' if '.navigationTitle(' in body or name in ROUTES or name.endswith(('Sheet','Editor')) else '子视图或组件'
        common = '复用列表或卡片样式' if re.search(r'\.appList\(|\.card\(|\bAppSectionCard\b',body) else '仅盘点'
        if common == '仅盘点' and 'WuMindStudioTheme.' in body:
            common = '引用统一主题，未逐控件验收'
        add(name,page,title,source,path,CHANGES.get(name,common))
        for state in STATES.get(name,[]):
            add(name,'页内状态',state,source,path+' → '+state,CHANGES.get(name,'仅盘点'))
    for name,kind,title,src in overlays:
        add(name,kind,title,src,paths.get(name,'待核对父入口 → '+name)+' → '+title,'入口登记')
    for title,via,name in EXTRA_ROUTES:
        change = '只读模拟快照，与原任务和历史隔离' if via.startswith('Testing →') else CHANGES.get(name,'入口登记')
        add(name,'其他入口',title,defs[name][1],via,change)
    for name,view,loc in captures:
        title = defs.get(view,(view,))[0]
        add(view,'演示启动',title,loc,'演示启动 -demo -screen '+name,'截图目录仅限显式演示启动')
    for link,target in LINKS.items():
        source='WuMindView.swift' if link.startswith('wumind/studio/') else ('WuMindSpotlightAndActivityPolicy.swift' if link.startswith('wumind/') else 'ShiftApp.swift')
        add('RootView','深链',target,source,'shiftreminder://'+link,'路由登记')
    for title,via in [('当前账号的对话或作品','Spotlight'),('工作留痕或数传计划','文件打开'),('乱斗资源包导入','打开 .arenapack'),('通知目标','通知中心')]:
        add('RootView','系统入口',title,'ShiftApp.swift',via+' → '+title,'路由登记')
    # UIKit extensions and WidgetConfiguration have no navigationTitle, so index their
    # actual system entry points explicitly, with the same source drift checks.
    for name,kind,title,route,change in [
        ('ShareViewController','分享扩展','招标收件箱','文件或微信 → 分享 → WuMind','窄屏纵排、读屏播报和保存前身份复核'),
        ('ShiftWidget','小组件','今日排班','主屏幕或锁屏 → 排班','锁屏收起班组，轻点打开当天'),
        ('WeekWidget','小组件','本周排班','主屏幕 → 本周排班','个人班次按系统隐私策略遮蔽'),
        ('NextDutyWidget','小组件','下次遥测','主屏幕或锁屏 → 下次遥测','锁屏收起队列详情'),
        ('PassCountdownWidget','小组件','过境倒计时','主屏幕或锁屏 → 过境倒计时','仅同步本机计划时间，默认隐藏锁屏详情，过期提示刷新'),
        ('CaptureWidget','小组件','快捷记录','主屏幕 → 快捷记录','待办标题按系统隐私策略遮蔽'),
        ('TeamDutyWidget','小组件','团队遥测','主屏幕或锁屏 → 团队遥测','锁屏默认隐藏同事姓名'),
        ('WuMindQuickWidget','小组件','WuMind 快捷入口','主屏幕或锁屏 → WuMind','锁屏默认隐藏作品名与对话数'),
        ('DutyLiveActivity','实时活动','值班倒计时','值班中 → 锁屏或灵动岛','保留倒计时，默认隐藏任务及卫星和地面站名称'),
        ('WuMindJobLiveActivity','实时活动','作品生成进度','生成中 → 锁屏或灵动岛','按状态显示进度，默认隐藏作品名和任务详情'),
        ('RecordControl','控制中心','工作记录','控制中心 → 工作记录','复用内部身份检查'),
        ('PhotoControl','控制中心','拍照记录','控制中心 → 拍照记录','复用内部身份检查'),
        ('SyncControl','控制中心','同步排班','控制中心 → 同步排班','复用变更确认与失败提示'),
    ]:
        source = 'TenderShareExtension/ShareViewController.swift' if kind=='分享扩展' else 'Widget/ShiftWidget.swift'
        if name == 'PassCountdownWidget':
            source = 'Widget/PassCountdownWidget.swift'
        swift = (ROOT / source).read_text()
        signature = re.search(r'\b(?:struct|class) '+name+r'\b', swift)
        if not signature:
            sys.exit(f'{title} 的系统入口需要重新核对')
        add(name,kind,title,source+':'+str(1+swift.count('\n',0,signature.start())),route,change)
    return sorted(rows,key=lambda r:(r[2],r[7]))

def check_routes(rows):
    """Offline consistency guards. These do not claim to verify runtime behavior."""
    views = ROOT / 'App/Views'
    providers = (views / 'AIProviderListView.swift').read_text()
    routes = re.findall(r'\.init\(destination: \.(\w+),.*workbenchID: "([^"]+)"', providers)
    existing = {'image','video','ppt','spatial3d','tender','code','live','speech','work','agentOS'}
    if not existing <= {key for key,_ in routes} or len(set(x[1] for x in routes)) != len(routes):
        sys.exit('工作台旧工具缺失或入口标识重复')
    if any(f'case .{key}:' not in providers[providers.index('var page: some View'):] for key,_ in routes):
        sys.exit('工作台缺少对应页面')
    workbench = (views / 'WuMindWorkbenchView.swift').read_text()
    launcher = (views / 'WorkspaceLauncherHomeView.swift').read_text()
    if re.findall(r'workspace\("([^"]+)"',launcher) != ['值班','WuMind']:
        sys.exit('首页工作区与约定不符')
    if not all(token in workbench for token in ('WuMindStudioLink.all', 'onOpenTool(link.destination)',
            'WuMindWorkbenchActivityPanelView(', 'wumind.quick.games', 'wumind.quick.drama')):
        sys.exit('工作台未挂载完整工具目录或快捷入口')
    if 'workspace.home.games' not in launcher or '.contextMenu' not in launcher:
        sys.exit('首页缺少长按游戏入口')
    department = (views / 'DepartmentPlannerView.swift').read_text()
    today = (views / 'TodayView.swift').read_text()
    if ('WeeklyPlannerView()' not in department or 'SatOpsLoginForm()' not in department
            or any(token in department for token in ('WeeklyReportBrowser(', 'SFSafariViewController(', 'WKWebView('))):
        sys.exit('部门工作台必须直接使用原生页面和部门登录')
    if ('today.games' not in today or 'games: matchingGame' not in workbench
            or today.count('DepartmentPlannerView()') < 2
            or 'NavigationLink { DepartmentPlannerView() }' not in (views/'WeeklyPlannerView.swift').read_text()
            or '{ DepartmentPlannerView() }' not in (views/'AllFeaturesView.swift').read_text()):
        sys.exit('缺少常用工作台或游戏入口')
    planner = (views/'WeeklyPlannerView.swift').read_text()
    if not all(x in planner for x in ('app.role == .admin', 'store.hoursDepartmentID != nil',
                                      'if canUseHours, let department', 'HoursAdminUnlock()')):
        sys.exit('请复核工时管理的会话和角色限制')
    if any(re.search(r'"[^"\n]*workbuddy', file.read_text(), re.I) for file in views.glob('*.swift')):
        sys.exit('请复核旧工作台是否仍有可见入口')
    for filename in ('WuMindView', 'WuMindWorkspaceSections', 'WuMindWorkbenchView',
                     'WuMindProfileTabView', 'WuMindAssetVaultView', 'WuMindStudioHubView'):
        if '.preferredColorScheme(.dark)' in (views / (filename+'.swift')).read_text():
            sys.exit(filename+' 可能强制深色主题')
    registered = {r[6] for r in rows if r[1] == '页面'}
    if set(ROUTES) - registered:
        sys.exit(f'需要更新静态入口 {sorted(set(ROUTES)-registered)}')
    if any(x.startswith(('=', '+', '-', '@', '\t')) for r in rows for x in r):
        sys.exit('清单字段可能被表格软件解释为公式，请核对源文案')

def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--check', action='store_true')
    args=cli.parse_args()
    rows=inventory()
    check_routes(rows)
    out=io.StringIO()
    writer=csv.writer(out,lineterminator='\n')
    writer.writerow(['页面','类型','入口路径或静态调用链','权限与主题线索','改动','验证状态','所属视图','代码位置'])
    writer.writerows(rows)
    if args.check:
        if not DEST.exists() or DEST.read_text() != out.getvalue():
            sys.exit('页面清单已变更，请运行 python3 scripts/yong_page_inventory.py 并检查差异')
    else:
        DEST.parent.mkdir(exist_ok=True)
        DEST.write_text(out.getvalue())
    print(len(rows),'条',dict(collections.Counter(x[1] for x in rows)))
if __name__=='__main__':
    main()
