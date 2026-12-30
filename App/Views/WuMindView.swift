import Combine
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Isolated composer draft container held as a non-observed reference by `WuMindWorkspaceView`
/// and observed ONLY by `WuMindIsolatedComposerBar`, so typing NEVER invalidates the chat transcript
/// or re-parses historical Markdown turns on every keystroke.
@MainActor
final class WuMindComposerDraftState: ObservableObject {
    @Published var text: String = ""

    private let legacyStorageKey = "wumind.unsentDraft.v1"
    private let keyPrefix = "wumind.unsentDraft.v2"
    private var activeOwnerID: String = WuMindAccountScopeRegistry.shared.activeOwnerID
    private var persistTask: Task<Void, Never>?

    private var storageKey: String {
        WuMindAccountStorageScope.scopedDefaultsKey(prefix: keyPrefix, ownerID: activeOwnerID)
    }

    var cleaned: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func setText(_ newText: String) {
        guard text != newText else { return }
        text = newText
        schedulePersist()
    }

    func clear() {
        persistTask?.cancel()
        persistTask = nil
        if !text.isEmpty {
            text = ""
        }
        UserDefaults.standard.removeObject(forKey: storageKey)
    }

    func switchAccount(to ownerID: String) {
        let normalized = WuMindAccountStorageScope.sanitize(ownerID)
        guard normalized != activeOwnerID else { return }
        flushPersist()
        persistTask?.cancel()
        persistTask = nil
        activeOwnerID = normalized
        let saved = UserDefaults.standard.string(forKey: storageKey) ?? ""
        text = saved
    }

    func restoreIfEmpty() {
        activeOwnerID = WuMindAccountScopeRegistry.shared.activeOwnerID
        guard text.isEmpty else { return }
        if let saved = UserDefaults.standard.string(forKey: storageKey), !saved.isEmpty {
            text = saved
            return
        }
        // One-time legacy fallback strictly for original local owner; NEVER expose to other accounts.
        if activeOwnerID == "local",
           let legacy = UserDefaults.standard.string(forKey: legacyStorageKey),
           !legacy.isEmpty {
            text = legacy
            UserDefaults.standard.set(legacy, forKey: storageKey)
            UserDefaults.standard.removeObject(forKey: legacyStorageKey)
        }
    }

    func schedulePersist() {
        persistTask?.cancel()
        let snapshot = text
        let key = storageKey
        persistTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            if snapshot.isEmpty {
                UserDefaults.standard.removeObject(forKey: key)
            } else {
                UserDefaults.standard.set(snapshot, forKey: key)
            }
        }
    }

    func flushPersist() {
        persistTask?.cancel()
        persistTask = nil
        if text.isEmpty {
            UserDefaults.standard.removeObject(forKey: storageKey)
        } else {
            UserDefaults.standard.set(text, forKey: storageKey)
        }
    }
}



/// Flagship multi-model AI aggregator workspace ("Yong").
/// Presented full-screen without the bottom duty tab bar; supports dual channels
/// (Own API Keys vs WUMIND Managed Real-Time Metered Gateway), file & photo uploads,
/// Skills center, direct GitHub repository context, persistent local session history,
/// and live collapsible chain-of-thought reasoning.
struct WuMindWorkspaceView: View {
    @ObservedObject private var store = WuMindStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    var onClose: (() -> Void)? = nil
    var onReturnHome: (() -> Void)? = nil
    var isStandaloneFullScreen: Bool = false
    var onHideDutyMode: (() -> Void)? = nil
    var onRestoreDutyMode: (() -> Void)? = nil

    // Non-observed reference: ONLY WuMindIsolatedComposerBar observes draftState.text,
    // preventing per-keystroke full-view & transcript re-renders!
    @State private var draftState = WuMindComposerDraftState()
    @State private var drawerOpen = false
    @State private var drawerSearch = ""
    @State private var includeArchivedInSearch = false
    @State private var showingArchivedSheet = false
    @State private var showingGlobalSearch = false
    @State private var showingOutlineSheet = false
    @State private var scrollToTurnID: UUID? = nil
    @State private var editingTurn: WuMindTurn? = nil
    @State private var editTurnDraft = ""
    @State private var splitArtifactPreview = true
    @State private var archiveUndoTarget: (id: UUID, title: String)? = nil
    @State private var archiveUndoTask: Task<Void, Never>? = nil
    @State private var showingModelHub = false
    @State private var showingSkills = false
    @State private var showingGitHub = false
    @State private var showingWallet = false
    @State private var showingProjects = false
    @State private var showingSchedules = false
    @State private var showingSettings = false
    @State private var showingSync = false
    @State private var showingInChatConnectors = false
    @State private var showingGeminiVoice = false
    @State private var showingRealtimeCall = false
    @State private var showingCamera = false
    @State private var showingMyWorks = false
    @State private var pendingWorksHighlightID: String? = nil
    @State private var regNameDraft = ""
    @State private var fetchingChatCatalog = false
    @State private var regBusy = false
    @State private var regError: String? = nil
    @State private var isTemporaryChat = false
    @State private var temporaryTurns: [WuMindTurn] = []
    @State private var temporaryGenerating = false
    @State private var temporaryTask: Task<Void, Never>? = nil
    @State private var temporaryElapsedSeconds: Int = 1
    @State private var temporaryClockTask: Task<Void, Never>? = nil
    @State private var showingFileImporter = false
    @State private var showingPhotoPicker = false
    @State private var pickedPhotoItem: PhotosPickerItem? = nil
    @State private var importingAttachment = false
    @State private var keyAfterModelHub: WuMindProvider?
    @State private var showingKeyFor: WuMindProvider?
    @State private var keyEditorService: AICompatibleChatService?
    @State private var confirmingClearAll = false
    @State private var confirmingTemporaryOfflineSend = false
    @State private var renamingConversation: WuMindConversation?
    @State private var renameDraft = ""

    @StateObject private var dictation = WuMindDictationController()
    @State private var dictationSeed = ""

    @State private var scrollFollow = WuMindScrollFollowState()
    @State private var compactedBannerExpanded = false
    @State private var comparingTurn: WuMindTurn? = nil
    @State private var openModelHubAfterComparison = false
    @State private var showingSharedMaterialsSheet = false

    @State private var toolboxPath: [ToolboxDestination] = []
    @State private var selectedMainTab: WuMindMainTab = .chat
    @State private var selectedChatBuild: WuMindChatBuild?
    @State private var showChatBuildConfirmation = false
    @State private var chatBuildMediaRoute: WuMindChatBuildService.MediaRoute?
    @State private var footageConversationID: UUID?
    @State private var footageSource: WuMindFootageSource?
    @State private var chatBuildPreview: WuMindLocalWork?
    @State private var editAfterPreview: ToolboxDestination?
    @State private var chatVideoStage: String?
    @State private var showVideoStageFixture = false
    @FocusState private var composerFocused: Bool

    @State private var transcriptJumpRequest = 0
    private let bottomAnchor = "wumind.chat.bottom"
    private let questionLimit = 200_000

    private static let allowedUploadTypes: [UTType] = {
        var types: [UTType] = [.pdf, .plainText, .commaSeparatedText, .json, .xml, .sourceCode, .utf8PlainText, .data]
        if let docx = UTType(filenameExtension: "docx") { types.append(docx) }
        if let xlsx = UTType(filenameExtension: "xlsx") { types.append(xlsx) }
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        return types
    }()

    enum WuMindMainTab: String, CaseIterable, Identifiable {
        case chat = "对话"
        case workbench = "工作台"
        case works = "资产"
        case profile = "我的"
        var id: String { rawValue }
        var iconName: String {
            switch self {
            case .chat: return "bubble.left.and.bubble.right.fill"
            case .workbench: return "sparkles.rectangle.stack.fill"
            case .works: return "square.stack.3d.up.fill"
            case .profile: return "person.crop.circle.fill"
            }
        }
        var accessibilityID: String {
            switch self {
            case .chat: return "wumind.tab.chat"
            case .workbench: return "wumind.tab.workbench"
            case .works: return "wumind.tab.works"
            case .profile: return "wumind.tab.profile"
            }
        }
    }

    enum ToolboxDestination: String, Identifiable, Hashable {
        case hub, live, image, video, spatial3d, agentOS, ppt, speech, code, work, tender
        var id: String { rawValue }
    }

    private func dismissKeyboard() {
        composerFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func openTool(_ destination: ToolboxDestination) {
        dismissKeyboard()
        toolboxPath.append(destination)
    }

    private func selectChatBuild(_ tool: WuMindChatBuild?) {
        guard !generating, !isTemporaryChat else {
            ToastCenter.shared.show("请先结束当前任务或退出临时聊天。", style: .info)
            return
        }
        selectedChatBuild = tool
        chatBuildMediaRoute = nil
        selectedMainTab = .chat
        if tool != nil { composerFocused = true }
    }

    private func launchWorkbenchTool(_ destination: ToolboxDestination) {
        openTool(destination)
    }

    private var turns: [WuMindTurn] {
        isTemporaryChat ? temporaryTurns : (store.activeConversation?.turns ?? [])
    }
    private var generating: Bool {
        isTemporaryChat ? temporaryGenerating : store.isGenerating
    }
    private var generatingInCurrentConversation: Bool {
        if isTemporaryChat { return temporaryGenerating }
        return store.isGenerating && store.activeGenerationConversationID == store.activeConversationID
    }
    private var cleanedDraft: String { draftState.cleaned }
    private var canSend: Bool {
        !generating
            && !fetchingChatCatalog
            && !importingAttachment
            && (!cleanedDraft.isEmpty || !store.pendingAttachments.isEmpty)
            && cleanedDraft.utf8.count <= questionLimit
    }

    private var canvasBackground: Color { WuMindStudioTheme.cinemaBG }
    private var elevatedSurface: Color { WuMindStudioTheme.cinemaSurface }
    private var subtleBorder: Color { WuMindStudioTheme.cinemaBorder }

    var body: some View {
        WuMindWorkspacePresentationHost(
            navigationRoot: WuMindWorkspaceNavigationRoot(
                store: store,
                draftState: draftState,
                dictation: dictation,
                isStandaloneFullScreen: isStandaloneFullScreen,
                canvasBackground: canvasBackground,
                elevatedSurface: elevatedSurface,
                subtleBorder: subtleBorder,
                activeAccentColor: activeAccentColor,
                colorScheme: colorScheme,
                turns: turns,
                lazyTranscriptTurns: lazyTranscriptTurns,
                liveTranscriptTail: liveTranscriptTail,
                generating: generating,
                generatingInCurrentConversation: generatingInCurrentConversation,
                usesBaselineStreamPresentation: usesBaselineStreamPresentation,
                usesNativeTranscriptGrowthAnchor: usesNativeTranscriptGrowthAnchor,
                headerModelTitle: headerModelTitle,
                compactHeaderModelName: compactHeaderModelName,
                compactComposerModelTitle: compactComposerModelTitle,
                composerPlaceholder: composerPlaceholder,
                canManualCompact: canManualCompact,
                baseContextTokens: baseContextEstimatedTokens,
                windowTokenBudget: activeWindowTokenBudget,
                questionLimit: questionLimit,
                bottomAnchor: bottomAnchor,
                filteredConversations: filteredConversations,
                splitArtifactPreview: splitArtifactPreview,
                toolboxPath: $toolboxPath,
                selectedMainTab: $selectedMainTab,
                drawerOpen: $drawerOpen,
                drawerSearch: $drawerSearch,
                includeArchivedInSearch: $includeArchivedInSearch,
                isTemporaryChat: $isTemporaryChat,
                temporaryElapsedSeconds: $temporaryElapsedSeconds,
                importingAttachment: $importingAttachment,
                footageSource: $footageSource,
                selectedChatBuild: $selectedChatBuild,
                chatBuildPreview: $chatBuildPreview,
                chatVideoStage: $chatVideoStage,
                scrollFollow: $scrollFollow,
                scrollToTurnID: $scrollToTurnID,
                transcriptJumpRequest: $transcriptJumpRequest,
                compactedBannerExpanded: $compactedBannerExpanded,
                regNameDraft: $regNameDraft,
                regBusy: regBusy,
                regError: regError,
                composerFocused: $composerFocused,
                onClose: onClose,
                onReturnHome: onReturnHome,
                onHideDutyMode: onHideDutyMode,
                onRestoreDutyMode: onRestoreDutyMode,
                onDismissKeyboard: dismissKeyboard,
                onOpenTool: openTool,
                onSelectChatBuild: selectChatBuild,
                onOpenModelHub: {
                    dismissKeyboard()
                    Haptics.tap()
                    showingModelHub = true
                },
                onToggleTemporaryChat: {
                    dismissKeyboard()
                    Haptics.select()
                    if isTemporaryChat {
                        exitTemporaryChat()
                    } else {
                        enterTemporaryChat()
                    }
                    selectedMainTab = .chat
                },
                onExitTemporaryChat: exitTemporaryChat,
                onNewChat: {
                    Haptics.tap()
                    if isTemporaryChat {
                        temporaryTask?.cancel()
                        temporaryClockTask?.cancel()
                        temporaryGenerating = false
                        temporaryTurns = []
                    } else {
                        store.startNewConversation()
                    }
                    store.clearAttachments()
                    draftState.clear()
                    selectedMainTab = .chat
                },
                onBackToWuMindHome: {
                    dismissKeyboard()
                    Haptics.tap()
                    if isTemporaryChat {
                        exitTemporaryChat()
                    } else {
                        store.flushSave()
                        store.startNewConversation()
                    }
                    store.clearAttachments()
                    draftState.clear()
                },
                onOpenProjects: {
                    dismissKeyboard()
                    showingProjects = true
                },
                onOpenSchedules: {
                    dismissKeyboard()
                    showingSchedules = true
                },
                onOpenSkills: {
                    dismissKeyboard()
                    Haptics.tap()
                    showingSkills = true
                },
                onOpenInChatConnectors: {
                    dismissKeyboard()
                    Haptics.tap()
                    showingInChatConnectors = true
                },
                onOpenWallet: {
                    dismissKeyboard()
                    showingWallet = true
                },
                onOpenSettings: {
                    dismissKeyboard()
                    showingSettings = true
                },
                onOpenSync: {
                    dismissKeyboard()
                    showingSync = true
                },
                onOpenGitHub: {
                    dismissKeyboard()
                    showingGitHub = true
                },
                onOpenSharedMaterials: {
                    dismissKeyboard()
                    showingSharedMaterialsSheet = true
                },
                onOpenArchivedSheet: {
                    showingArchivedSheet = true
                },
                onOpenOutlineSheet: {
                    showingOutlineSheet = true
                },
                onConfirmClearAll: {
                    confirmingClearAll = true
                },
                onOpenRecentWork: { workID in
                    pendingWorksHighlightID = workID
                    showingMyWorks = true
                },
                onSubmitRegistration: submitMandatoryRegistration,
                onCopyText: copyText,
                onExportMarkdownFile: exportConversationMarkdownFile,
                onExportPDF: exportConversationPDF,
                onBuildConversationMarkdown: buildConversationMarkdown,
                onSelectSlashCommand: handleSlashCommand,
                onSelectMention: handleMentionSelection,
                onManualCompact: {
                    dismissKeyboard()
                    if let convoID = store.activeConversationID {
                        store.triggerManualCompaction(conversationID: convoID)
                    }
                },
                onOpenVoiceInput: {
                    dismissKeyboard()
                    Haptics.tap()
                    showingGeminiVoice = true
                },
                onOpenRealtimeVoice: {
                    dismissKeyboard()
                    Haptics.tap()
                    showingRealtimeCall = true
                },
                onStopGeneration: {
                    Haptics.tap()
                    if isTemporaryChat {
                        temporaryTask?.cancel()
                        temporaryClockTask?.cancel()
                        temporaryGenerating = false
                    } else {
                        store.stopGeneration()
                    }
                },
                onRequestSend: { requestSend() },
                onRegenerateQuestion: { question in
                    guard !generating else { return }
                    draftState.setText(question)
                    requestSend()
                },
                onManageKey: { provider in
                    showingKeyFor = provider
                },
                onCompareTurn: { turn in
                    dismissKeyboard()
                    comparingTurn = turn
                },
                onEditAndBranchTurn: { turn in
                    guard !generating else { return }
                    Haptics.tap()
                    editTurnDraft = turn.question
                    editingTurn = turn
                },
                onArchiveConversation: performArchive,
                onRenameConversation: { convo in
                    renameDraft = convo.title
                    renamingConversation = convo
                }
            ),
            importEvents: WuMindWorkspaceImportAndEventsModifier(
                store: store,
                allowedUploadTypes: Self.allowedUploadTypes,
                isTemporaryChat: isTemporaryChat,
                showingPhotoPicker: $showingPhotoPicker,
                pickedPhotoItem: $pickedPhotoItem,
                showingFileImporter: $showingFileImporter,
                onOwnerChanged: { newOwner in
                    footageSource = nil
                    chatBuildMediaRoute = nil
                    draftState.switchAccount(to: newOwner)
                },
                onConversationChanged: { id in
                    if id != footageConversationID { footageSource = nil }
                },
                onTemporaryChatChanged: { _ in footageSource = nil },
                onImportedFiles: handleImportedFiles,
                onPickedPhoto: handlePickedPhoto
            ),
            sheetsA: WuMindWorkspaceSheetsGroupAModifier(
                store: store,
                isTemporaryChat: isTemporaryChat,
                showingInChatConnectors: $showingInChatConnectors,
                showingPhotoPicker: $showingPhotoPicker,
                showingCamera: $showingCamera,
                showingFileImporter: $showingFileImporter,
                showingGitHub: $showingGitHub,
                showingSkills: $showingSkills,
                showingGeminiVoice: $showingGeminiVoice,
                showingRealtimeCall: $showingRealtimeCall,
                comparingTurn: $comparingTurn,
                openModelHubAfterComparison: $openModelHubAfterComparison,
                showingSharedMaterialsSheet: $showingSharedMaterialsSheet,
                showingModelHub: $showingModelHub,
                keyAfterModelHub: $keyAfterModelHub,
                showingKeyFor: $showingKeyFor,
                keyEditorService: $keyEditorService,
                showingWallet: $showingWallet,
                onLaunchWorkbenchTool: launchWorkbenchTool,
                onOpenTool: openTool,
                onCapturedCameraImage: handleCapturedCameraImage
            ),
            sheetsB: WuMindWorkspaceSheetsGroupBModifier(
                store: store,
                showingSkills: $showingSkills,
                showingGitHub: $showingGitHub,
                showingProjects: $showingProjects,
                showingSchedules: $showingSchedules,
                showingSettings: $showingSettings,
                showingSync: $showingSync,
                showingWallet: $showingWallet,
                showingModelHub: $showingModelHub,
                showingKeyFor: $showingKeyFor,
                keyEditorService: $keyEditorService
            )
        )
        .modifier(WuMindWorkspaceSheetsGroupCModifier(
            store: store,
            horizontalSizeClass: horizontalSizeClass,
            splitArtifactPreview: splitArtifactPreview,
            isTemporaryChat: isTemporaryChat,
            turns: turns,
            chatVideoStage: $chatVideoStage,
            showVideoStageFixture: $showVideoStageFixture,
            chatBuildPreview: $chatBuildPreview,
            editAfterPreview: $editAfterPreview,
            showingGlobalSearch: $showingGlobalSearch,
            showingOutlineSheet: $showingOutlineSheet,
            scrollToTurnID: $scrollToTurnID,
            showingMyWorks: $showingMyWorks,
            pendingWorksHighlightID: $pendingWorksHighlightID,
            showingArchivedSheet: $showingArchivedSheet,
            selectedMainTab: $selectedMainTab,
            drawerOpen: $drawerOpen,
            onOpenTool: openTool,
            onExitTemporaryChat: exitTemporaryChat
        ))
        .modifier(WuMindWorkspaceAlertsModifier(
            store: store,
            headerModelTitle: headerModelTitle,
            renamingConversation: $renamingConversation,
            renameDraft: $renameDraft,
            editingTurn: $editingTurn,
            editTurnDraft: $editTurnDraft,
            showChatBuildConfirmation: $showChatBuildConfirmation,
            selectedChatBuild: $selectedChatBuild,
            chatBuildMediaRoute: $chatBuildMediaRoute,
            confirmingTemporaryOfflineSend: $confirmingTemporaryOfflineSend,
            confirmingClearAll: $confirmingClearAll,
            onBeginRequest: beginRequest,
            onApproveTemporaryOfflineSend: { requestSend(temporaryOfflineApproved: true) }
        ))
        .modifier(WuMindWorkspaceLifecycleModifier(
            store: store,
            scenePhase: scenePhase,
            archiveUndoTarget: archiveUndoTarget,
            onUndoArchive: undoArchive,
            onShortcutNewChat: {
                Haptics.tap()
                if isTemporaryChat { exitTemporaryChat() }
                store.startNewConversation()
                store.clearAttachments()
                draftState.clear()
                selectedMainTab = .chat
                composerFocused = true
            },
            onShortcutGlobalSearch: {
                Haptics.tap()
                dismissKeyboard()
                showingGlobalSearch = true
            },
            onSelectMainTab: { selectedMainTab = $0 },
            onAppear: handleWorkspaceAppear,
            onDutyDraftNotification: applyPendingDutyHandoffIfNeeded,
            onPromptDraftNotification: applyPendingPromptHandoffIfNeeded,
            onDeepLinkNotification: applyPendingWuMindDeepLinkIfNeeded,
            onDisappear: {
                // Leaving the screen does not cancel store-owned tasks. iOS can still suspend the process.
                dictation.stop()
                dismissKeyboard()
                store.flushSave()
            }
        ))
        .toolbarBackground(WuMindStudioTheme.cinemaBG, for: .navigationBar)
        .onChange(of: drawerOpen) { opened in
            if opened { dismissKeyboard() }
        }
        .onChange(of: selectedMainTab) { tab in
            if tab != .chat && composerFocused { dismissKeyboard() }
        }
    }

    private func applyPendingDutyHandoffIfNeeded() {
        guard let draft = store.consumePendingDutyHandoffDraft() else { return }
        if isTemporaryChat {
            exitTemporaryChat()
        }
        store.startNewConversation()
        selectedMainTab = .chat
        drawerOpen = false
        showingMyWorks = false
        draftState.setText(draft)
        ToastCenter.shared.show("已带入值班草稿，核对后再发送", style: .success)
    }

    private func applyPendingPromptHandoffIfNeeded() {
        guard let draft = WuMindPromptHandoffBox.shared.consume() else { return }
        if isTemporaryChat {
            exitTemporaryChat()
        }
        selectedMainTab = .chat
        drawerOpen = false
        showingMyWorks = false
        draftState.setText(draft)
        composerFocused = true
    }

    private func applyPendingWuMindDeepLinkIfNeeded() {
        guard let link = WuMindDeepLinkRouter.shared.consumePending() else { return }
        switch link {
        case .conversation(let convoID):
            if isTemporaryChat {
                exitTemporaryChat()
            }
            if store.conversations.contains(where: { $0.id == convoID }) {
                store.openConversation(convoID)
                selectedMainTab = .chat
                drawerOpen = false
                showingMyWorks = false
            } else {
                ToastCenter.shared.show("未找到对应对话，可能已被删除或归属其他账号。", style: .error)
            }
        case .work(let workID):
            drawerOpen = false
            pendingWorksHighlightID = workID
            showingMyWorks = true
        case .works:
            drawerOpen = false
            pendingWorksHighlightID = nil
            showingMyWorks = true
        case .newChat:
            if isTemporaryChat { exitTemporaryChat() }
            store.startNewConversation()
            selectedMainTab = .chat
            drawerOpen = false
            showingMyWorks = false
            composerFocused = true
        case .voice:
            selectedMainTab = .chat
            drawerOpen = false
            showingMyWorks = false
            showingRealtimeCall = true
        case .studio(let rawID):
            drawerOpen = false
            showingMyWorks = false
            switch rawID.lowercased() {
            case "image": openTool(.image)
            case "video": openTool(.video)
            case "ppt": openTool(.ppt)
            case "3d", "spatial3d": openTool(.spatial3d)
            case "code": openTool(.code)
            case "tender": openTool(.tender)
            default: selectedMainTab = .workbench
            }
        }
    }

    private func handleWorkspaceAppear() {
        #if DEBUG
        if WuMindStore.longHistoryQA || WuMindChatPageReview.enabled { return }
        if AppStore.isDemo, ProcessInfo.processInfo.arguments.contains("-wumind-code-preview-qa"), chatBuildPreview == nil {
            let works = WuMindWorksStore.shared
            let sample = works.recordSubmittedTask(workType: .code, title: "计数器", prompt: "生成计数器", modelID: "fixture", syncToCloud: false)
            let page = #"<html><body><button onclick="this.textContent='计数 1'">计数 0</button></body></html>"#
            chatBuildPreview = works.completeWork(id: sample.id, assetData: Data(("<!doctype html>" + page).utf8),
                                                 assetMime: "text/html", assetExtension: "html", syncToCloud: false)
            return
        }
        if AppStore.isDemo, ProcessInfo.processInfo.arguments.contains("-wumind-video-stage-qa") {
            showVideoStageFixture = true
        }
        if AppStore.isDemo, ProcessInfo.processInfo.arguments.contains("-wumind-transcript-qa"),
           temporaryTurns.isEmpty {
            isTemporaryChat = true
            let detail = Array(repeating: "长回复测试段落，使用固定文字，不发出任何模型请求。", count: 45).joined(separator: "\n\n")
            let preview = """
            预览已生成。地图支持缩放，点击不同区域可以查看公开数据。

            - 向下滑动查看更多内容。
            - 键盘 `1–6` 切换指标，`Esc` 取消选择。
            """
            temporaryTurns = [WuMindTurn(
                question: "检查对话折叠", reasoning: "此文本只用于验证思考折叠。",
                reasoningSeconds: 3, answer: preview + "\n\n## 示例详情\n\n" + detail,
                modelLabel: "Yong 界面样例", provider: .deepSeek, isDeepThinking: true, state: .complete
            )]
            return
        }
        #endif
        if regNameDraft.isEmpty {
            let candidate = AppAccountManager.shared.externalProfile?.nickname
                ?? AppStore.shared.myRosterName
                ?? ""
            if !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                regNameDraft = candidate
            }
        }
        draftState.restoreIfEmpty()
        applyPendingDutyHandoffIfNeeded()
        applyPendingPromptHandoffIfNeeded()
        applyPendingWuMindDeepLinkIfNeeded()
        if store.channel == .managed && store.hasGatewayURL {
            Task { @MainActor in
                await store.autoEnsureManagedAccountIfNeeded()
                if WuMindStore.shared.managedSessionToken != nil {
                    try? await store.refreshManagedAccount()
                }
            }
        }
    }

    // MARK: - Mandatory WUMIND User Registration Gate (Internal Duty + External Users Alike)

    private func submitMandatoryRegistration() {
        let name = regNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        regBusy = true
        regError = nil
        dismissKeyboard()
        Task { @MainActor in
            defer { regBusy = false }
            do {
                _ = try await store.registerWuMindUser(displayName: name)
                if store.hasGatewayURL {
                    ToastCenter.shared.show("已登录 Yong", style: .success)
                    if store.channel == .managed { try? await store.syncManagedGatewayConfig() }
                } else {
                    ToastCenter.shared.show("本机资料已保存。内置服务尚未配置，请联系管理员。", style: .info)
                }
            } catch WuMindGatewayClient.GatewayError.network {
                regError = WuMindGatewayDiagnostics.lastNetworkErrorHint
                    ?? WuMindGatewayClient.GatewayError.network.errorDescription
            } catch {
                regError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private var headerModelTitle: String {
        store.activeModelDisplayName
    }

    private var compactHeaderModelName: String {
        let name = headerModelTitle
        if name.count <= 14 { return name }
        return String(name.prefix(13)) + "…"
    }

    // MARK: - Transcript / Welcome Canvas

    private var usesBaselineStreamPresentation: Bool {
        #if DEBUG
        return store.streamBenchmark?.batchedBaseline == true
        #else
        return false
        #endif
    }

    private var usesNativeTranscriptGrowthAnchor: Bool {
        if #available(iOS 18, *) { return !usesBaselineStreamPresentation }
        return false
    }

    /// The last turn while it is being generated; rendered after the lazy stack.
    private var liveTranscriptTail: WuMindTurn? {
        guard let last = turns.last, store.activeTurnID == last.id else { return nil }
        return last
    }

    private var lazyTranscriptTurns: ArraySlice<WuMindTurn> {
        let history = turns
        return liveTranscriptTail == nil ? history[...] : history.dropLast()
    }

    private func handleSlashCommand(_ cmd: WuMindSlashCommand) {
        let remainder = WuMindSlashCommand.stripLeadingCommand(from: draftState.text)
        switch cmd.action {
        case .webResearch:
            store.webSearchEnabled = true
            let body = remainder.isEmpty ? (cmd.promptPrefix ?? "") : remainder
            draftState.setText(body)
            composerFocused = true
        case .buildImage:
            selectChatBuild(.image)
            draftState.setText(remainder)
        case .buildVideo:
            selectChatBuild(.video)
            draftState.setText(remainder)
        case .buildPPT:
            selectChatBuild(.ppt)
            draftState.setText(remainder)
        case .build3D:
            selectChatBuild(.spatial3d)
            draftState.setText(remainder)
        case .buildCode:
            selectChatBuild(.code)
            draftState.setText(remainder)
        case .shortDrama:
            draftState.setText(remainder)
            openTool(.video)
        case .dutyBrief:
            let today = DayKey.today
            let shift = AppStore.shared.shift(on: today) ?? "今日班次"
            let logText = WorkLogStore.shared.handoverSummary(for: today, store: AppStore.shared)
            let draft = "请帮我把今天（\(today.description)，\(shift)）的值班情况整理成简洁的微信交班简报（严格按事实汇总）：\n\(logText.isEmpty ? "（请补充本班重点事项）" : logText)"
            draftState.setText(draft)
            composerFocused = true
        case .clearContext:
            store.startNewConversation()
            store.clearAttachments()
            draftState.clear()
            selectedChatBuild = nil
            ToastCenter.shared.show("已开启新对话", style: .success)
        }
    }

    private func handleMentionSelection(_ item: WuMindComposerMentionItem) {
        switch item {
        case .project(let proj):
            store.selectProject(proj.id, startFreshChat: false)
            draftState.setText(WuMindMentionQuery.replacingTrailingMention(in: draftState.text, with: ""))
            ToastCenter.shared.show("已绑定项目「\(proj.name)」", style: .success)
        case .skill(let skill):
            store.selectSkill(skill)
            draftState.setText(WuMindMentionQuery.replacingTrailingMention(in: draftState.text, with: ""))
            ToastCenter.shared.show("已切换技能「\(skill.name)」", style: .success)
        case .work(let work):
            let title = work.title.isEmpty ? work.workType.title : work.title
            let snippet = "「\(title)（\(work.workType.title) v\(work.versionNumber)）」"
            draftState.setText(WuMindMentionQuery.replacingTrailingMention(in: draftState.text, with: snippet))
        case .dutyToday:
            guard !AppAccountManager.shared.isExternalRestricted else { return }
            let today = DayKey.today
            let shift = AppStore.shared.shift(on: today) ?? "无排班"
            let snippet = "今日（\(today.description)，我的班次：\(shift)）"
            draftState.setText(WuMindMentionQuery.replacingTrailingMention(in: draftState.text, with: snippet))
        }
        composerFocused = true
    }

    private func makeExportTurns() -> [WuMindExportTurn] {
        turns.map { t in
            WuMindExportTurn(
                question: t.question,
                answer: t.answer,
                modelLabel: t.modelLabel,
                timestampText: t.createdAt.formatted(date: .abbreviated, time: .shortened)
            )
        }
    }

    private func buildConversationMarkdown() -> String {
        let title = store.activeConversation?.title ?? "Yong 对话记录"
        return WuMindConversationExporter.markdown(title: title, turns: makeExportTurns())
    }

    private func exportConversationMarkdownFile() {
        let md = buildConversationMarkdown()
        let rawTitle = (store.activeConversation?.title ?? "Yong-对话")
            .replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let filename = "\(rawTitle.isEmpty ? "WUMIND-对话" : String(rawTitle.prefix(32))).md"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        do {
            try md.write(to: url, atomically: true, encoding: .utf8)
            WuMindConversationPDFExporter.presentShareSheet(items: [url])
        } catch {
            ToastCenter.shared.show("导出 Markdown 失败：\(error.localizedDescription)", style: .error)
        }
    }

    private func exportConversationPDF() {
        let title = store.activeConversation?.title ?? "Yong 对话记录"
        let html = WuMindConversationExporter.printableHTML(title: title, turns: makeExportTurns())
        guard let url = WuMindConversationPDFExporter.renderPDF(html: html, title: title) else {
            ToastCenter.shared.show("生成 PDF 失败，请改用 Markdown 导出。", style: .error)
            return
        }
        WuMindConversationPDFExporter.presentShareSheet(items: [url])
    }

    // MARK: - Flagship Multi-Model Capsule Composer

    private var composerPlaceholder: String {
        if footageSource != nil { return "例：删除第 2 到 5 秒，字幕改为「到达现场」" }
        if let tool = selectedChatBuild, !isTemporaryChat { return tool.promptPlaceholder }
        if !store.pendingAttachments.isEmpty {
            return "针对已上传的 \(store.pendingAttachments.count) 个附件提问…"
        }
        if let proj = store.activeProject {
            return "向「\(proj.name)」提问…"
        }
        if let repo = store.attachedGitHubContext {
            return "结合 \(repo.repo.fullName) 提问，或输入消息…"
        }
        if let skill = store.activeSkill {
            return "以「\(skill.name)」模式向 Yong 提问…"
        }
        return "问 Yong，或输入 / 快捷指令 · @ 引用上下文"
    }

    private var compactComposerModelTitle: String {
        let name = headerModelTitle
        if name.count <= 13 { return name }
        return String(name.prefix(12)) + "…"
    }

    private var activeAccentColor: Color {
        store.channel == .managed ? WuMindStudioTheme.accent : store.activeProviderForDisplay.brandColor
    }

    private func performArchive(_ convo: WuMindConversation) {
        Haptics.tap()
        _ = store.archiveConversation(convo.id)
        archiveUndoTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
            archiveUndoTarget = (id: convo.id, title: convo.title)
        }
        archiveUndoTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                if archiveUndoTarget?.id == convo.id {
                    archiveUndoTarget = nil
                }
            }
        }
    }

    private func undoArchive(_ id: UUID) {
        archiveUndoTask?.cancel()
        archiveUndoTask = nil
        _ = store.unarchiveConversation(id)
        withAnimation(.easeOut(duration: 0.2)) {
            archiveUndoTarget = nil
        }
        ToastCenter.shared.show("已撤销归档，对话已恢复", style: .success)
    }

    private var filteredConversations: [WuMindConversation] {
        let q = drawerSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            return store.activeConversations
        }
        return store.searchConversations(query: q, includeArchived: includeArchivedInSearch)
    }

    // MARK: - Composer File & Photo Attachment Importers

    private func handleImportedFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .failure:
            ToastCenter.shared.show("未选择文件", style: .info)
        case .success(let urls):
            guard !urls.isEmpty else { return }
            let movieTypes = ["mov", "mp4", "m4v"]
            let owner = store.currentStorageOwnerID
            let conversation = store.activeConversationID
            if urls.contains(where: { movieTypes.contains($0.pathExtension.lowercased()) }) {
                guard urls.count == 1, !isTemporaryChat, store.pendingAttachments.isEmpty, let url = urls.first else {
                    ToastCenter.shared.show("请在普通对话中单独选择一个视频文件。", style: .info)
                    return
                }
                importingAttachment = true
                Task { @MainActor in
                    defer { importingAttachment = false }
                    do {
                        let source = try await Task.detached(priority: .userInitiated) {
                            let granted = url.startAccessingSecurityScopedResource()
                            defer { if granted { url.stopAccessingSecurityScopedResource() } }
                            return try WuMindFootageSource(copying: url)
                        }.value
                        guard store.currentStorageOwnerID == owner, store.activeConversationID == conversation, !isTemporaryChat else { return }
                        footageConversationID = conversation
                        footageSource = source
                        selectedChatBuild = nil
                    } catch { ToastCenter.shared.show("未能读取视频素材。", style: .error) }
                }
                return
            }
            importingAttachment = true
            Task { @MainActor in
                defer { importingAttachment = false }
                var addedCount = 0
                var lastError: String?
                for url in urls.prefix(4) {
                    let granted = url.startAccessingSecurityScopedResource()
                    defer { if granted { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let data = try await Task.detached(priority: .userInitiated) {
                            let file = try FileHandle(forReadingFrom: url)
                            defer { try? file.close() }
                            let limit = WuMindAttachmentParser.maxFileBytes
                            let data = try file.read(upToCount: limit + 1) ?? Data()
                            guard data.count <= limit else { throw WuMindAttachmentParser.ParseError.fileTooLarge }
                            return data
                        }.value
                        let filename = url.lastPathComponent
                        let ext = url.pathExtension.lowercased()
                        let doc: WuMindAttachmentParser.ExtractedDocument
                        if ["png", "jpg", "jpeg", "heic", "webp"].contains(ext) {
                            doc = try await WuMindAttachmentHelper.extractImageAttachment(data: data, filename: filename)
                        } else {
                            doc = try await Task.detached(priority: .userInitiated) {
                                try WuMindAttachmentParser.extract(data: data, filename: filename)
                            }.value
                        }
                        guard store.currentStorageOwnerID == owner, store.activeConversationID == conversation else { return }
                        store.addAttachment(doc)
                        addedCount += 1
                    } catch {
                        lastError = (error as? LocalizedError)?.errorDescription ?? "无法解析文件 \(url.lastPathComponent)"
                    }
                }
                if addedCount > 0 {
                    ToastCenter.shared.show("已附加 \(addedCount) 个文件", style: .success)
                } else if let lastError {
                    ToastCenter.shared.show(lastError, style: .error)
                }
            }
        }
    }

    private func handlePickedPhoto(_ item: PhotosPickerItem) {
        importingAttachment = true
        Task { @MainActor in
            defer {
                importingAttachment = false
                pickedPhotoItem = nil
            }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    ToastCenter.shared.show("未能读取所选图片", style: .error)
                    return
                }
                let stamp = Int(Date().timeIntervalSince1970) % 10_000
                let doc = try await WuMindAttachmentHelper.extractImageAttachment(data: data, filename: "图片_\(stamp).jpg")
                store.addAttachment(doc)
                ToastCenter.shared.show("已识别并附加图片内容", style: .success)
            } catch {
                ToastCenter.shared.show((error as? LocalizedError)?.errorDescription ?? "图片解析失败", style: .error)
            }
        }
    }

    private func handleCapturedCameraImage(_ image: UIImage) {
        importingAttachment = true
        Task { @MainActor in
            defer {
                importingAttachment = false
            }
            do {
                guard let jpeg = image.jpegData(compressionQuality: 0.86) else {
                    ToastCenter.shared.show("未能编码拍照图片", style: .error)
                    return
                }
                let stamp = Int(Date().timeIntervalSince1970) % 10_000
                let doc = try await WuMindAttachmentHelper.extractImageAttachment(data: jpeg, filename: "拍照_\(stamp).jpg")
                store.addAttachment(doc)
                ToastCenter.shared.show("已拍照并附加识图内容", style: .success)
            } catch {
                ToastCenter.shared.show((error as? LocalizedError)?.errorDescription ?? "拍照图片解析失败", style: .error)
            }
        }
    }

    // MARK: - Sending & Streaming Engine (Dual Channel + Attachments + Skills + GitHub)

    private func requestSend(temporaryOfflineApproved: Bool = false) {
        guard canSend else { return }
        dismissKeyboard()
        if let source = footageSource {
            guard store.pendingAttachments.isEmpty, let edit = WuMindFootageEdit(instruction: cleanedDraft) else {
                ToastCenter.shared.show("请单独使用视频素材，例如：删除第 2 到 5 秒，字幕改为「到达现场」。", style: .info)
                return
            }
            selectedChatBuild = .video
            chatBuildMediaRoute = .footage(source, edit)
            showChatBuildConfirmation = true
            return
        }
        // Local intranet Duty queries run 100% on-device with zero external LLM calls,
        // so they must work immediately regardless of API key / gateway / active model configuration.
        if store.pendingAttachments.isEmpty,
           WuMindDutyQueryEngine.classifyIntent(
               prompt: cleanedDraft,
               timezoneID: Calendar.app.timeZone.identifier,
               knownPeople: Array(AppStore.shared.roster.keys)
           ) != nil {
            selectedChatBuild = nil
            beginRequest()
            return
        }
        if isTemporaryChat && store.webSearchEnabled && !temporaryOfflineApproved {
            confirmingTemporaryOfflineSend = true
            return
        }
        let requestedBuild = isTemporaryChat ? nil : (selectedChatBuild ?? WuMindChatBuild.detectRequest(cleanedDraft))
        if let tool = requestedBuild, tool == .image || tool == .video {
            let attachments = store.pendingAttachments
            if cleanedDraft.isEmpty || attachments.count > 1 || attachments.contains(where: { $0.document.makeAIImageAttachment() == nil }) {
                ToastCenter.shared.show("请填写描述。对话生图最多支持一张参考图片。", style: .info)
                return
            }
            do {
                chatBuildMediaRoute = try WuMindChatBuildService.mediaRoute(for: tool, using: store, hasReference: !attachments.isEmpty, prompt: cleanedDraft)
                selectedChatBuild = tool
                showChatBuildConfirmation = true
            } catch {
                ToastCenter.shared.show(error.localizedDescription, style: .warning)
            }
            return
        }
        if store.channel == .managed {
            guard store.hasGatewayURL else {
                ToastCenter.shared.show("此版本尚未配置 Yong 内置服务，请联系管理员。", style: .warning)
                return
            }
            guard store.activeManagedModel != nil else {
                let draft = cleanedDraft
                let attachments = store.pendingAttachments.map(\.id)
                let owner = store.currentStorageOwnerID
                let conversation = store.activeConversationID
                fetchingChatCatalog = true
                Task { @MainActor in
                    do {
                        try await store.syncManagedGatewayConfig()
                        fetchingChatCatalog = false
                        guard store.channel == .managed, store.currentStorageOwnerID == owner,
                              store.activeConversationID == conversation, cleanedDraft == draft,
                              store.pendingAttachments.map(\.id) == attachments else { return }
                        if store.activeManagedModel != nil {
                            requestSend(temporaryOfflineApproved: temporaryOfflineApproved)
                        } else if store.enabledManagedModels.isEmpty {
                            ToastCenter.shared.show("内置服务暂未提供可用的对话模型，请联系管理员。", style: .warning)
                        } else {
                            ToastCenter.shared.show("原模型当前不可用，请从列表选择模型。", style: .info)
                            showingModelHub = true
                        }
                    } catch {
                        fetchingChatCatalog = false
                        ToastCenter.shared.show(error.localizedDescription, style: .warning)
                    }
                }
                return
            }
            selectedChatBuild = requestedBuild
            if requestedBuild != nil { showChatBuildConfirmation = true }
            else { beginRequest() }
            return
        }
        let provider = store.selectedProvider
        guard provider.hasKey else {
            showingKeyFor = provider
            return
        }
        if provider != .deepSeek && store.selectedModelID.isEmpty {
            showingModelHub = true
            return
        }
        selectedChatBuild = requestedBuild
        if requestedBuild != nil { showChatBuildConfirmation = true }
        else { beginRequest() }
    }

    // MARK: - 1M Context Engine & Claude-Style Auto-Compaction

    private var activeCompleteSnapshots: [WuMindContextEngine.TurnSnapshot] {
        (store.activeConversation?.turns ?? [])
            .filter { $0.state == .complete && !$0.answer.isEmpty }
            .map { WuMindContextEngine.TurnSnapshot(question: $0.question, answer: $0.answer) }
    }

    private var activeWindowTokenBudget: Int {
        let providerRaw = store.activeProviderForDisplay.rawValue
        let modelID = store.channel == .managed
            ? (store.activeManagedModel?.id ?? "deepseek-reasoner")
            : store.selectedModelID
        return WuMindContextEngine.supportedWindowTokens(
            provider: providerRaw,
            modelID: modelID,
            preferredCap: store.maxContextTokens
        )
    }

    /// Pre-computed history + attachment token estimate independent of live typing draft,
    /// so `WuMindIsolatedComposerBar` can add draft tokens in O(1) without re-evaluating parent body.
    private var baseContextEstimatedTokens: Int {
        let convo = store.activeConversation
        let attachmentEstimate = store.pendingAttachments.reduce("") { $0 + $1.document.extractedText }
        return WuMindContextEngine.planContext(
            turns: activeCompleteSnapshots,
            existingSummary: convo?.compactedSummary,
            compactedTurnCount: convo?.safeCompactedTurnCount ?? 0,
            pendingPrompt: attachmentEstimate,
            systemPrompt: store.composedSystemPrompt(),
            maxWindowTokens: activeWindowTokenBudget
        ).estimatedTokens
    }

    private var canManualCompact: Bool {
        guard let convo = store.activeConversation else { return false }
        let snapshots = convo.turns
            .filter { $0.state == .complete && !$0.answer.isEmpty }
            .map { WuMindContextEngine.TurnSnapshot(question: $0.question, answer: $0.answer) }
        return WuMindContextEngine.planManualCompaction(
            turns: snapshots,
            compactedTurnCount: convo.safeCompactedTurnCount
        ) != nil
    }

    private func enterTemporaryChat() {
        selectedChatBuild = nil
        temporaryTask?.cancel()
        temporaryClockTask?.cancel()
        temporaryGenerating = false
        temporaryElapsedSeconds = 1
        temporaryTurns = []
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            isTemporaryChat = true
        }
        ToastCenter.shared.show("已进入临时聊天（不记录历史、不读写记忆）", style: .success)
    }

    private func exitTemporaryChat() {
        temporaryTask?.cancel()
        temporaryClockTask?.cancel()
        temporaryGenerating = false
        temporaryElapsedSeconds = 1
        temporaryTurns = []
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            isTemporaryChat = false
        }
    }

    private func beginRequest() {
        let sendStarted = Date()
        dictation.stop()
        let userText = cleanedDraft
        let attachments = store.pendingAttachments
        guard !generating, (!userText.isEmpty || !attachments.isEmpty), userText.utf8.count <= questionLimit else { return }

        let displayQuestion = userText.isEmpty ? "请帮我精读并分析我上传的附件内容" : userText
        let prepStarted = ProcessInfo.processInfo.systemUptime
        let attachmentContext = WuMindDocumentChunker.formatGroundedContext(
            query: displayQuestion,
            documents: attachments.map(\.document)
        )
        let outgoingPrompt: String = {
            guard !attachmentContext.isEmpty else { return displayQuestion }
            return "\(attachmentContext)\n\n用户提问：\n\(displayQuestion)"
        }()
        let attachmentNames = attachments.isEmpty ? nil : attachments.map { $0.document.filename }
        let imageAttachments = attachments.compactMap { $0.document.makeAIImageAttachment() }
        let attachmentPrepMs = attachments.isEmpty ? 0 : Int((ProcessInfo.processInfo.systemUptime - prepStarted) * 1000)
        let autoRepoName = store.attachedGitHubContext == nil ? WuMindGitHubClient.detectRepoInText(displayQuestion) : nil

        if let tool = selectedChatBuild, !isTemporaryChat {
            guard store.startChatBuild(tool, question: displayQuestion, prompt: outgoingPrompt,
                                       attachments: attachments, mediaRoute: chatBuildMediaRoute) else { return }
            if case .footage = chatBuildMediaRoute { footageConversationID = store.activeConversationID }
            if tool == .video { chatVideoStage = store.activeConversation?.turns.last?.chatBuildWorkID }
            chatBuildMediaRoute = nil
            selectedChatBuild = nil
            draftState.clear()
            store.clearAttachments()
            scrollFollow.jumpToLatest()
            return
        }

        draftState.clear()
        store.clearAttachments()
        scrollFollow.jumpToLatest()

        if isTemporaryChat {
            beginTemporaryRequest(
                displayQuestion: displayQuestion,
                outgoingPrompt: outgoingPrompt,
                attachmentNames: attachmentNames,
                imageAttachments: imageAttachments
            )
            return
        }

        if !attachments.isEmpty {
            store.archiveAttachmentsToActiveConversation(attachments, initialPrompt: displayQuestion)
        }

        store.startGeneration(
            displayQuestion: displayQuestion,
            outgoingPrompt: outgoingPrompt,
            attachmentNames: attachmentNames,
            imageAttachments: imageAttachments,
            autoRepoName: autoRepoName, sendTriggeredAt: sendStarted, attachmentPrepMs: attachmentPrepMs
        )
    }

    /// Runs strictly in-memory temporary conversation turns without ever saving to disk,
    /// conversation history, cloud sync, or long-term memories.
    private func beginTemporaryRequest(
        displayQuestion: String,
        outgoingPrompt: String,
        attachmentNames: [String]?,
        imageAttachments: [AIProviderMessage.ImageAttachment]
    ) {
        let turnID = UUID()
        let provider = store.activeProviderForDisplay
        let isDeep = store.deepThinking && store.activeSupportsDeepThinking
        let modelLabel = "\(headerModelTitle) · 临时"
        let resolvedModelID = store.channel == .managed
            ? (store.activeManagedModel?.id ?? store.managedSelectedModelID)
            : store.selectedModelID
        let ownIsRelay: Bool = {
            guard store.channel == .ownAPI, let mp = provider.multiProvider else { return false }
            return ((try? AIProvider.normalizedBaseURL(AIProviderEndpoints.baseURL(for: mp))) ?? nil) != nil
        }()

        var priorMessages: [AIProviderMessage] = []
        for t in temporaryTurns where t.state == .complete && !t.answer.isEmpty {
            priorMessages.append(AIProviderMessage(role: .user, text: t.question))
            priorMessages.append(AIProviderMessage(role: .assistant, text: t.answer))
        }
        priorMessages.append(AIProviderMessage(role: .user, text: outgoingPrompt, images: imageAttachments))

        let turn = WuMindTurn(
            id: turnID,
            question: displayQuestion,
            modelLabel: modelLabel,
            provider: provider,
            isDeepThinking: isDeep,
            state: .generating,
            attachmentNames: attachmentNames
        )
        temporaryTurns.append(turn)

        if imageAttachments.isEmpty,
           let dutyExec = WuMindDutyBridge.tryExecuteLocalDutyQuery(prompt: displayQuestion, activeModelLabel: modelLabel) {
            if let idx = temporaryTurns.firstIndex(where: { $0.id == turnID }) {
                temporaryTurns[idx].modelLabel = "本机内网直查 · 零外发（临时）"
                temporaryTurns[idx].actualChannelLabel = "App 内网只读引擎（独立于 \(modelLabel)）"
                temporaryTurns[idx].answer = dutyExec.formattedReport
                temporaryTurns[idx].state = .complete
            }
            temporaryGenerating = false
            return
        }

        if let violation = WuMindModelCapabilityMatrix.validateChatRequest(
            providerRaw: provider.rawValue,
            modelID: resolvedModelID,
            connectionLabel: store.activeDataDestinationLabel,
            isRelayBaseURL: ownIsRelay,
            deepThinking: isDeep,
            attachedImageCount: imageAttachments.count
        ) {
            if let idx = temporaryTurns.firstIndex(where: { $0.id == turnID }) {
                temporaryTurns[idx].failureStage = "发送前能力校验（未扣费）"
                temporaryTurns[idx].state = .failed(violation.userMessage)
            }
            temporaryGenerating = false
            return
        }

        temporaryGenerating = true
        temporaryElapsedSeconds = 1
        let tempStartedAt = Date()
        temporaryClockTask?.cancel()
        temporaryClockTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { break }
                temporaryElapsedSeconds = max(1, Int(Date().timeIntervalSince(tempStartedAt).rounded(.down)) + 1)
            }
        }

        // Notice: temporary mode intentionally omits long-term user memories!
        let systemPrompt = "你是 Yong AI 助手。当前处于「临时无痕聊天」模式，请直接、专业、清晰地回答用户问题。"

        temporaryTask?.cancel()
        temporaryTask = Task { @MainActor in
            defer {
                temporaryClockTask?.cancel()
                temporaryClockTask = nil
                temporaryGenerating = false
            }
            do {
                let res = try await store.runStatelessChat(
                    messages: priorMessages,
                    systemPrompt: systemPrompt,
                    deepThinking: isDeep,
                    onReasoningDelta: { r in
                        if let idx = temporaryTurns.firstIndex(where: { $0.id == turnID }) {
                            temporaryTurns[idx].reasoning = r
                        }
                    },
                    onAnswerDelta: { a in
                        if let idx = temporaryTurns.firstIndex(where: { $0.id == turnID }) {
                            temporaryTurns[idx].answer = a
                        }
                    }
                )
                try Task.checkCancellation()
                if let idx = temporaryTurns.firstIndex(where: { $0.id == turnID }) {
                    temporaryTurns[idx].reasoning = res.reasoning
                    temporaryTurns[idx].answer = res.answer
                    temporaryTurns[idx].state = .complete
                }
            } catch is CancellationError {
                if let idx = temporaryTurns.firstIndex(where: { $0.id == turnID }) {
                    temporaryTurns[idx].state = .stopped
                }
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? "临时聊天请求失败，请检查模型配置或网络。"
                if let idx = temporaryTurns.firstIndex(where: { $0.id == turnID }) {
                    temporaryTurns[idx].state = .failed(msg)
                }
            }
        }
    }

    private func copyText(_ text: String) {
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
        ToastCenter.shared.show("已复制", style: .success)
    }
}

/// Isolated composer view observing ONLY `WuMindComposerDraftState`, so typing every character
/// never triggers re-evaluation of `WuMindWorkspaceView`, `transcriptView`, or historical turns.
struct WuMindIsolatedComposerBar: View {
    @ObservedObject var draftState: WuMindComposerDraftState
    @ObservedObject var store: WuMindStore
    @ObservedObject var dictation: WuMindDictationController

    let placeholder: String
    let activeAccentColor: Color
    let elevatedSurface: Color
    let subtleBorder: Color
    let colorScheme: ColorScheme
    let generating: Bool
    let importingAttachment: Bool
    let isTemporaryChat: Bool
    let canManualCompact: Bool
    let baseContextTokens: Int
    let windowTokenBudget: Int
    let questionLimit: Int
    let compactModelTitle: String
    let headerModelTitle: String
    var composerFocused: FocusState<Bool>.Binding
    let selectedBuild: WuMindChatBuild?
    let onSelectBuild: (WuMindChatBuild?) -> Void
    let onSelectSlashCommand: (WuMindSlashCommand) -> Void
    let onSelectMention: (WuMindComposerMentionItem) -> Void

    let onOpenProjects: () -> Void
    let onOpenSkills: () -> Void
    let onOpenGitHub: () -> Void
    let onOpenSharedMaterials: () -> Void
    let onOpenConnectors: () -> Void
    let onOpenModelHub: () -> Void
    let onManualCompact: () -> Void
    let onDismissKeyboard: () -> Void
    let onOpenVoiceInput: () -> Void
    let onOpenRealtimeVoice: () -> Void
    let onStop: () -> Void
    let onSend: () -> Void

    var body: some View {
        let cleaned = draftState.cleaned
        let draftTokens = cleaned.isEmpty ? 0 : WuMindContextEngine.estimateTokens(cleaned)
        let liveTokens = baseContextTokens + draftTokens
        let liveRatio = windowTokenBudget > 0 ? min(1.0, Double(liveTokens) / Double(windowTokenBudget)) : 0
        let overLimit = draftState.text.utf8.count > questionLimit
        let canSendNow = !generating
            && !importingAttachment
            && (!cleaned.isEmpty || !store.pendingAttachments.isEmpty)
            && !overLimit
        let draftBinding = Binding<String>(
            get: { draftState.text },
            set: { draftState.setText($0) }
        )

        let expanded = composerFocused.wrappedValue && !generating
        VStack(spacing: 6) {
            if !generating && !draftState.text.isEmpty {
                WuMindComposerAutocompleteBar(
                    draftText: draftState.text,
                    store: store,
                    isTemporaryChat: isTemporaryChat,
                    allowInternal: !AppAccountManager.shared.isExternalRestricted,
                    elevatedSurface: elevatedSurface,
                    subtleBorder: subtleBorder,
                    onSelectSlashCommand: onSelectSlashCommand,
                    onSelectMention: onSelectMention
                )
            }

            VStack(alignment: .leading, spacing: expanded ? 10 : 4) {
                WuMindComposerAttachmentsStrip(
                    store: store,
                    dictation: dictation,
                    importingAttachment: importingAttachment,
                    isTemporaryChat: isTemporaryChat,
                    cleanedDraft: cleaned,
                    liveEstimatedTokens: liveTokens,
                    onOpenProjects: onOpenProjects,
                    onOpenSkills: onOpenSkills,
                    onOpenGitHub: onOpenGitHub,
                    onOpenSharedMaterials: onOpenSharedMaterials
                )

                WuMindComposerTextInput(
                    placeholder: placeholder,
                    draft: draftBinding,
                    generating: generating,
                    composerFocused: composerFocused
                )

                WuMindComposerActionButtons(
                    store: store,
                    activeAccentColor: activeAccentColor,
                    generating: generating,
                    importingAttachment: importingAttachment,
                    isFocused: composerFocused.wrappedValue,
                    isOverLimit: overLimit,
                    canSend: canSendNow,
                    canManualCompact: canManualCompact,
                    liveUsageRatio: liveRatio,
                    liveEstimatedTokens: liveTokens,
                    compactModelTitle: compactModelTitle,
                    headerModelTitle: headerModelTitle,
                    canOfferBuild: !isTemporaryChat,
                    selectedBuild: selectedBuild,
                    onSelectBuild: onSelectBuild,
                    onOpenSkills: onOpenSkills,
                    onOpenConnectors: onOpenConnectors,
                    onOpenModelHub: onOpenModelHub,
                    onManualCompact: onManualCompact,
                    onDismissKeyboard: onDismissKeyboard,
                    onOpenVoiceInput: onOpenVoiceInput,
                    onOpenRealtimeVoice: onOpenRealtimeVoice,
                    onStop: onStop,
                    onSend: onSend
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, expanded ? 14 : 6)
            .padding(.bottom, expanded ? 12 : 7)
            .background {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(elevatedSurface)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(composerFocused.wrappedValue ? Color.primary.opacity(0.27) : subtleBorder,
                                  lineWidth: 1)
                    .allowsHitTesting(false)
            }

        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: 780)
        .frame(maxWidth: .infinity)
    }
}

#if DEBUG
struct WuMindHistoryStreamProgress: View {
    @ObservedObject var buffer: WuMindStreamBuffer

    var body: some View {
        Text("样本字节 \(buffer.answer.text.utf8.count)")
            .font(.caption.monospacedDigit())
            .accessibilityIdentifier("wumind.qa.liveBytes")
            .accessibilityValue(String(buffer.answer.text.utf8.count))
    }
}
#endif

@available(iOS 18.0, *)
struct WuMindNativeTranscriptAnchor: ViewModifier {
    let followsGrowth: Bool
    let jumpRequest: Int
    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        content
            .defaultScrollAnchor(followsGrowth ? .bottom : .top, for: .sizeChanges)
            .scrollPosition($position)
            .onChange(of: jumpRequest) { _, _ in
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { position.scrollTo(edge: .bottom) }
            }
    }
}

/// Geometry stays local to this observer. Offsets update during scrolling without invalidating chat rows.
private final class WuMindScrollGeometry: ObservableObject {
    private(set) var frame = CGRect.null
    let layoutChanges = PassthroughSubject<Void, Never>()

    func update(_ next: CGRect) {
        let sizeChanged = frame.size != next.size || frame.isNull
        frame = next
        if sizeChanged { layoutChanges.send() }
    }
}

struct WuMindScrollFollower: View {
    nonisolated static let viewport = "wumind.transcript.viewport"
    let streamBuffer: WuMindStreamBuffer
    let viewportHeight: CGFloat
    let baseline: Bool
    let onCheck: (Bool) -> Void
    @StateObject private var geometry = WuMindScrollGeometry()

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(Self.viewport))
            } action: { frame in
                geometry.update(frame)
            }
            .onChange(of: viewportHeight) { _ in geometry.layoutChanges.send() }
            .onReceive((baseline ? streamBuffer.answerLayoutChanges : geometry.layoutChanges).throttle(
                for: .milliseconds(210), scheduler: RunLoop.main, latest: true
            )) { _ in
                guard !geometry.frame.isNull else { return }
                onCheck(baseline || WuMindTranscriptPresentation.needsScrollToRevealBottom(
                    contentBottom: Double(geometry.frame.maxY), viewportHeight: Double(viewportHeight)
                ))
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// Isolated streaming leaf view observing `WuMindStreamBuffer` so ONLY the active turn redraws at ~12.5 Hz.
struct WuMindStreamingTurnView: View {
    let turn: WuMindTurn
    @ObservedObject var streamBuffer: WuMindStreamBuffer
    let baseline: Bool
    let streamSmoothMode: Bool
    let thinkingStartedAt: Date?
    let elevatedSurface: Color
    let subtleBorder: Color
    let onCopy: (String) -> Void
    let onRetryPrompt: (String) -> Void
    let onRegenerate: () -> Void
    let onManageKey: () -> Void
    let onOpenWallet: () -> Void

    var body: some View {
        var liveTurn = turn
        if !streamBuffer.reasoning.isEmpty {
            liveTurn.reasoning = streamBuffer.reasoning
        }
        if let sec = streamBuffer.reasoningSeconds {
            liveTurn.reasoningSeconds = sec
        }
        if !streamBuffer.answer.text.isEmpty {
            liveTurn.answer = streamBuffer.answer.text
        }
        if !streamBuffer.agentSteps.isEmpty {
            liveTurn.agentSteps = streamBuffer.agentSteps
        }
        if !streamBuffer.liveWebCitations.isEmpty {
            liveTurn.webCitations = streamBuffer.liveWebCitations
        }
        if !streamBuffer.liveAgentCitations.isEmpty {
            liveTurn.agentCitations = streamBuffer.liveAgentCitations
        }
        if !streamBuffer.liveToolFailures.isEmpty {
            liveTurn.toolFailureNotices = streamBuffer.liveToolFailures
        }
        if let lead = streamBuffer.inlineIntroLead, !lead.isEmpty {
            liveTurn.assistantIntroLead = lead
        }
        return WuMindTurnView(
            turn: liveTurn,
            liveAnswer: baseline || streamBuffer.answer.text.isEmpty ? nil : streamBuffer.answer,
            isLast: true,
            isGenerating: true,
            liveElapsedSeconds: streamBuffer.liveElapsedSeconds,
            streamSmoothMode: streamSmoothMode,
            activeAgentPhase: streamBuffer.activeAgentPhase,
            inlineStatusKind: streamBuffer.inlineStatusKind,
            inlineStatusText: streamBuffer.inlineStatusText,
            thinkingStartedAt: thinkingStartedAt,
            elevatedSurface: elevatedSurface,
            subtleBorder: subtleBorder,
            onCopy: onCopy,
            onRetryPrompt: onRetryPrompt,
            onRegenerate: onRegenerate,
            onManageKey: onManageKey,
            onOpenWallet: onOpenWallet
        )
    }
}

// MARK: - Turn & Thinking Process View

struct WuMindTurnView: View, Equatable {
    let turn: WuMindTurn
    let liveAnswer: WuMindStreamingAnswer?
    let isLast: Bool
    let isGenerating: Bool
    let liveElapsedSeconds: Int
    let streamSmoothMode: Bool
    let activeAgentPhase: String?
    let inlineStatusKind: WuMindStreamBuffer.InlineStatusKind?
    let inlineStatusText: String?
    let thinkingStartedAt: Date?
    let elevatedSurface: Color
    let subtleBorder: Color
    let onCopy: (String) -> Void
    let onRetryPrompt: (String) -> Void
    let onRegenerate: () -> Void
    let onManageKey: () -> Void
    let onOpenWallet: () -> Void
    let onCompare: (() -> Void)?
    let onAdoptComparison: ((UUID) -> Void)?
    let onRecoverTask: (() -> Void)?
    let onQuoteFollowUp: ((String) -> Void)?
    let onEditAndBranch: (() -> Void)?
    let onSwitchBranch: ((Int) -> Void)?
    let hasCompareAction: Bool
    let hasRecoverAction: Bool
    let hasEditAction: Bool

    init(
        turn: WuMindTurn,
        liveAnswer: WuMindStreamingAnswer? = nil,
        isLast: Bool,
        isGenerating: Bool,
        liveElapsedSeconds: Int = 1,
        streamSmoothMode: Bool = true,
        activeAgentPhase: String? = nil,
        inlineStatusKind: WuMindStreamBuffer.InlineStatusKind? = nil,
        inlineStatusText: String? = nil,
        thinkingStartedAt: Date?,
        elevatedSurface: Color,
        subtleBorder: Color,
        onCopy: @escaping (String) -> Void,
        onRetryPrompt: @escaping (String) -> Void,
        onRegenerate: @escaping () -> Void,
        onManageKey: @escaping () -> Void,
        onOpenWallet: @escaping () -> Void,
        onCompare: (() -> Void)? = nil,
        onAdoptComparison: ((UUID) -> Void)? = nil,
        onRecoverTask: (() -> Void)? = nil,
        onQuoteFollowUp: ((String) -> Void)? = nil,
        onEditAndBranch: (() -> Void)? = nil,
        onSwitchBranch: ((Int) -> Void)? = nil
    ) {
        self.turn = turn
        self.liveAnswer = liveAnswer
        self.isLast = isLast
        self.isGenerating = isGenerating
        self.liveElapsedSeconds = liveElapsedSeconds
        self.streamSmoothMode = streamSmoothMode
        self.activeAgentPhase = activeAgentPhase
        self.inlineStatusKind = inlineStatusKind
        self.inlineStatusText = inlineStatusText
        self.thinkingStartedAt = thinkingStartedAt
        self.elevatedSurface = elevatedSurface
        self.subtleBorder = subtleBorder
        self.onCopy = onCopy
        self.onRetryPrompt = onRetryPrompt
        self.onRegenerate = onRegenerate
        self.onManageKey = onManageKey
        self.onOpenWallet = onOpenWallet
        self.onCompare = onCompare
        self.onAdoptComparison = onAdoptComparison
        self.onRecoverTask = onRecoverTask
        self.onQuoteFollowUp = onQuoteFollowUp
        self.onEditAndBranch = onEditAndBranch
        self.onSwitchBranch = onSwitchBranch
        self.hasCompareAction = onCompare != nil
        self.hasRecoverAction = onRecoverTask != nil
        self.hasEditAction = onEditAndBranch != nil
    }

    nonisolated static func == (lhs: WuMindTurnView, rhs: WuMindTurnView) -> Bool {
        lhs.turn == rhs.turn
            && lhs.liveAnswer?.revision == rhs.liveAnswer?.revision
            && lhs.thinkingStartedAt == rhs.thinkingStartedAt
            && lhs.isLast == rhs.isLast
            && lhs.isGenerating == rhs.isGenerating
            && lhs.liveElapsedSeconds == rhs.liveElapsedSeconds
            && lhs.streamSmoothMode == rhs.streamSmoothMode
            && lhs.activeAgentPhase == rhs.activeAgentPhase
            && lhs.inlineStatusKind == rhs.inlineStatusKind
            && lhs.inlineStatusText == rhs.inlineStatusText
            && lhs.elevatedSurface == rhs.elevatedSurface
            && lhs.subtleBorder == rhs.subtleBorder
            && lhs.hasCompareAction == rhs.hasCompareAction
            && lhs.hasRecoverAction == rhs.hasRecoverAction
            && lhs.hasEditAction == rhs.hasEditAction
    }

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ScaledMetric(relativeTo: .body) private var messageSize = 16.0
    @ScaledMetric(relativeTo: .footnote) private var disclosureSize = 14.0
    @State private var thinkingExpanded = false
    @ScaledMetric(relativeTo: .body) private var streamingBodySize = 16.0
    @State private var answerExpansionOverride: Bool?
    @State private var showingPrimaryInCompactCompare = false

    private var isCurrentlyThinking: Bool {
        isGenerating && turn.answer.isEmpty && (turn.isDeepThinking || !turn.reasoning.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WuMindTurnQuestionBubbleView(
                turn: turn,
                isGenerating: isGenerating,
                messageSize: messageSize,
                elevatedSurface: elevatedSurface,
                subtleBorder: subtleBorder,
                onCopy: onCopy,
                onEditAndBranch: onEditAndBranch,
                onSwitchBranch: onSwitchBranch
            )

            WuMindTurnAssistantSectionView(
                turn: turn,
                liveAnswer: liveAnswer,
                isLast: isLast,
                isGenerating: isGenerating,
                isCurrentlyThinking: isCurrentlyThinking,
                liveElapsedSeconds: liveElapsedSeconds,
                streamSmoothMode: streamSmoothMode,
                activeAgentPhase: activeAgentPhase,
                inlineStatusKind: inlineStatusKind,
                inlineStatusText: inlineStatusText,
                messageSize: messageSize,
                disclosureSize: disclosureSize,
                streamingBodySize: streamingBodySize,
                elevatedSurface: elevatedSurface,
                subtleBorder: subtleBorder,
                horizontalSizeClass: horizontalSizeClass,
                thinkingExpanded: $thinkingExpanded,
                answerExpansionOverride: $answerExpansionOverride,
                showingPrimaryInCompactCompare: $showingPrimaryInCompactCompare,
                onCopy: onCopy,
                onRetryPrompt: onRetryPrompt,
                onRegenerate: onRegenerate,
                onManageKey: onManageKey,
                onOpenWallet: onOpenWallet,
                onCompare: onCompare,
                onAdoptComparison: onAdoptComparison,
                onRecoverTask: onRecoverTask,
                onQuoteFollowUp: onQuoteFollowUp,
                onEditAndBranch: onEditAndBranch
            )
        }
    }
}

private struct WuMindTurnQuestionBubbleView: View {
    let turn: WuMindTurn
    let isGenerating: Bool
    let messageSize: CGFloat
    let elevatedSurface: Color
    let subtleBorder: Color
    let onCopy: (String) -> Void
    let onEditAndBranch: (() -> Void)?
    let onSwitchBranch: ((Int) -> Void)?

    var body: some View {
        // User prompt pill (with uploaded attachment badges if any)
        HStack {
            Spacer(minLength: 44)
            VStack(alignment: .trailing, spacing: 6) {
                if let names = turn.attachmentNames, !names.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(names, id: \.self) { name in
                            Label(name, systemImage: "paperclip")
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(elevatedSurface, in: Capsule())
                                .overlay(Capsule().strokeBorder(subtleBorder, lineWidth: 0.8))
                        }
                    }
                }
                Text(turn.question)
                    .font(.system(size: messageSize))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 11)
                    .background(
                        elevatedSurface,
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(subtleBorder, lineWidth: 0.8)
                    )
                    .contextMenu {
                        if let onEditAndBranch, !isGenerating {
                            Button {
                                onEditAndBranch()
                            } label: {
                                Label("编辑并重新提问", systemImage: "pencil.line")
                            }
                        }
                        Button {
                            onCopy(turn.question)
                        } label: {
                            Label("复制提问", systemImage: "doc.on.doc")
                        }
                    }
                    .accessibilityLabel(Text("你：\(turn.question)"))

                if let branchList = turn.branches, branchList.count > 1, let onSwitchBranch, !isGenerating {
                    let curIdx = min(max(0, turn.activeBranchIndex ?? (branchList.count - 1)), branchList.count - 1)
                    HStack(spacing: 4) {
                        Button {
                            onSwitchBranch(-1)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.caption2.weight(.bold))
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.plain)
                        .disabled(curIdx <= 0)
                        .foregroundStyle(curIdx <= 0 ? Color.secondary.opacity(0.4) : Color.primary)
                        .accessibilityLabel("上一个回答版本")

                        Text("\(curIdx + 1) / \(branchList.count)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)

                        Button {
                            onSwitchBranch(1)
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.plain)
                        .disabled(curIdx >= branchList.count - 1)
                        .foregroundStyle(curIdx >= branchList.count - 1 ? Color.secondary.opacity(0.4) : Color.primary)
                        .accessibilityLabel("下一个回答版本")
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(elevatedSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(subtleBorder, lineWidth: 0.8))
                    .accessibilityIdentifier("wumind.turn.branchSwitcher")
                }
            }
        }
    }
}

private struct WuMindTurnAssistantSectionView: View {
    let turn: WuMindTurn
    let liveAnswer: WuMindStreamingAnswer?
    let isLast: Bool
    let isGenerating: Bool
    let isCurrentlyThinking: Bool
    let liveElapsedSeconds: Int
    let streamSmoothMode: Bool
    let activeAgentPhase: String?
    let inlineStatusKind: WuMindStreamBuffer.InlineStatusKind?
    let inlineStatusText: String?
    let messageSize: CGFloat
    let disclosureSize: CGFloat
    let streamingBodySize: CGFloat
    let elevatedSurface: Color
    let subtleBorder: Color
    let horizontalSizeClass: UserInterfaceSizeClass?
    @Binding var thinkingExpanded: Bool
    @Binding var answerExpansionOverride: Bool?
    @Binding var showingPrimaryInCompactCompare: Bool
    let onCopy: (String) -> Void
    let onRetryPrompt: (String) -> Void
    let onRegenerate: () -> Void
    let onManageKey: () -> Void
    let onOpenWallet: () -> Void
    let onCompare: (() -> Void)?
    let onAdoptComparison: ((UUID) -> Void)?
    let onRecoverTask: (() -> Void)?
    let onQuoteFollowUp: ((String) -> Void)?
    let onEditAndBranch: (() -> Void)?

    var body: some View {
        let activeInlineText = isGenerating ? (inlineStatusText ?? activeAgentPhase) : nil
        let webCites = turn.webCitations ?? []
        let agentCites = turn.agentCitations ?? []
        let toolFails = turn.toolFailureNotices ?? []

        // Assistant editorial response: a quiet model signature, then the answer on the canvas.
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: turn.provider.iconName)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .accessibilityHidden(true)
                Text(turn.modelLabel)
                    .font(.system(size: messageSize, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
            }

            WuMindTurnStatusRowView(
                turn: turn,
                isGenerating: isGenerating,
                liveElapsedSeconds: liveElapsedSeconds,
                inlineStatusKind: inlineStatusKind,
                activeInlineText: activeInlineText,
                elevatedSurface: elevatedSurface,
                subtleBorder: subtleBorder
            )

            // Official DeepSeek-style collapsible Thinking Process block
            if !turn.reasoning.isEmpty || (isCurrentlyThinking && activeInlineText == nil) {
                WuMindTurnThinkingBlockView(
                    turn: turn,
                    isGenerating: isGenerating,
                    isCurrentlyThinking: isCurrentlyThinking,
                    liveElapsedSeconds: liveElapsedSeconds,
                    disclosureSize: disclosureSize,
                    subtleBorder: subtleBorder,
                    thinkingExpanded: $thinkingExpanded
                )
            }

            if !turn.answer.isEmpty {
                WuMindTurnAnswerBlockView(
                    turn: turn,
                    liveAnswer: liveAnswer,
                    isGenerating: isGenerating,
                    streamSmoothMode: streamSmoothMode,
                    messageSize: messageSize,
                    disclosureSize: disclosureSize,
                    streamingBodySize: streamingBodySize,
                    elevatedSurface: elevatedSurface,
                    subtleBorder: subtleBorder,
                    answerExpansionOverride: $answerExpansionOverride,
                    onCopy: onCopy
                )
            }

            // Structured Persisted Citations (Web Sources + Separate Agent Citations) & Honest Tool Failure Notice
            if !webCites.isEmpty || !WuMindToolTruthfulnessPolicy.visibleAgentCitations(from: agentCites).isEmpty || !toolFails.isEmpty {
                WuMindTurnCitationsSection(
                    webCitations: webCites,
                    agentCitations: agentCites,
                    failureNotices: toolFails,
                    elevatedSurface: elevatedSurface,
                    subtleBorder: subtleBorder,
                    onRetry: (!isGenerating && isLast) ? onRegenerate : nil
                )
            }

            // Dual-Model Cross-Review & Side-by-Side Comparison Cards
            if let comps = turn.comparisons, !comps.isEmpty {
                ForEach(comps) { comp in
                    WuMindTurnComparisonCardView(
                        turn: turn,
                        comp: comp,
                        horizontalSizeClass: horizontalSizeClass,
                        elevatedSurface: elevatedSurface,
                        subtleBorder: subtleBorder,
                        showingPrimaryInCompactCompare: $showingPrimaryInCompactCompare,
                        onCopy: onCopy,
                        onAdoptComparison: onAdoptComparison
                    )
                }
            }

            WuMindTurnStateFooterView(
                turn: turn,
                isLast: isLast,
                isCurrentlyThinking: isCurrentlyThinking,
                activeInlineText: activeInlineText,
                liveElapsedSeconds: liveElapsedSeconds,
                elevatedSurface: elevatedSurface,
                subtleBorder: subtleBorder,
                onCopy: onCopy,
                onRetryPrompt: onRetryPrompt,
                onRegenerate: onRegenerate,
                onManageKey: onManageKey,
                onOpenWallet: onOpenWallet,
                onCompare: onCompare,
                onRecoverTask: onRecoverTask,
                onQuoteFollowUp: onQuoteFollowUp,
                onEditAndBranch: onEditAndBranch
            )
        }
        .padding(.leading, 2)
    }
}

private struct WuMindTurnStatusRowView: View {
    @Environment(\.dynamicTypeSize) private var statusTypeSize
    let turn: WuMindTurn
    let isGenerating: Bool
    let liveElapsedSeconds: Int
    let inlineStatusKind: WuMindStreamBuffer.InlineStatusKind?
    let activeInlineText: String?
    let elevatedSurface: Color
    let subtleBorder: Color

    var body: some View {
        // Reference-Recording Single Shared Inline Status Row (real event-driven: searching -> reading -> agent)
        if isGenerating, turn.chatBuildWorkID != nil {
            let statusLayout = statusTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 8))
            statusLayout {
                ProgressView().controlSize(.small)
                Text(activeInlineText ?? "正在准备构建")
                    .lineLimit(statusTypeSize.isAccessibilitySize ? nil : 2)
                    .truncationMode(.tail)
                Text("· \(max(1, liveElapsedSeconds)) 秒")
                    .monospacedDigit()
                    .fixedSize()
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("wumind.chat.buildProgress")
        } else if isGenerating && (activeInlineText != nil || turn.assistantIntroLead != nil) {
            WuMindInlineStatusRow(
                introLead: turn.assistantIntroLead,
                kind: inlineStatusKind,
                text: activeInlineText,
                isActive: isGenerating && turn.answer.isEmpty
            )
        } else if !isGenerating, let steps = turn.agentSteps, !steps.isEmpty {
            // Collapsible trace available after turn finishes (not stacked on top of live inline row)
            WuMindAgentTraceCard(
                steps: steps,
                activePhase: nil,
                isGenerating: false,
                elevatedSurface: elevatedSurface,
                subtleBorder: subtleBorder
            )
        }
    }
}

private struct WuMindTurnStateFooterView: View {
    let turn: WuMindTurn
    let isLast: Bool
    let isCurrentlyThinking: Bool
    let activeInlineText: String?
    let liveElapsedSeconds: Int
    let elevatedSurface: Color
    let subtleBorder: Color
    let onCopy: (String) -> Void
    let onRetryPrompt: (String) -> Void
    let onRegenerate: () -> Void
    let onManageKey: () -> Void
    let onOpenWallet: () -> Void
    let onCompare: (() -> Void)?
    let onRecoverTask: (() -> Void)?
    let onQuoteFollowUp: ((String) -> Void)?
    let onEditAndBranch: (() -> Void)?

    var body: some View {
        switch turn.state {
        case .generating:
            if turn.answer.isEmpty && !isCurrentlyThinking && activeInlineText == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在连接模型并生成… \(max(1, liveElapsedSeconds))s")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
        case .complete:
            WuMindTurnCompleteFooterView(
                turn: turn,
                isLast: isLast,
                elevatedSurface: elevatedSurface,
                subtleBorder: subtleBorder,
                onCopy: onCopy,
                onRegenerate: onRegenerate,
                onOpenWallet: onOpenWallet,
                onCompare: onCompare,
                onQuoteFollowUp: onQuoteFollowUp,
                onEditAndBranch: onEditAndBranch
            )
        case .stopped:
            WuMindTurnStoppedFooterView(
                turn: turn,
                isLast: isLast,
                onRetryPrompt: onRetryPrompt,
                onRegenerate: onRegenerate,
                onRecoverTask: onRecoverTask
            )
        case .failed(let message):
            WuMindTurnFailedFooterView(
                turn: turn,
                message: message,
                isLast: isLast,
                onRetryPrompt: onRetryPrompt,
                onRegenerate: onRegenerate,
                onManageKey: onManageKey,
                onOpenWallet: onOpenWallet,
                onRecoverTask: onRecoverTask
            )
        }
    }
}

private struct WuMindTurnCompleteFooterView: View {
    let turn: WuMindTurn
    let isLast: Bool
    let elevatedSurface: Color
    let subtleBorder: Color
    let onCopy: (String) -> Void
    let onRegenerate: () -> Void
    let onOpenWallet: () -> Void
    let onCompare: (() -> Void)?
    let onQuoteFollowUp: ((String) -> Void)?
    let onEditAndBranch: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var footerSize
    @State private var showTurnDetails = false

    private var hasDetails: Bool {
        (turn.actualChannelLabel?.isEmpty == false)
            || turn.callTrace != nil
            || turn.firstTokenMs != nil
            || turn.totalLatencyMs != nil
            || turn.costYuan != nil
    }

    @ViewBuilder
    private var actions: some View {
        Button { onCopy(turn.answer) } label: {
            Label("复制", systemImage: "doc.on.doc")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(elevatedSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(subtleBorder, lineWidth: 0.85))
        }
        .buttonStyle(.plain)

        if let onQuoteFollowUp, !turn.answer.isEmpty {
            Button { onQuoteFollowUp(turn.answer) } label: {
                Label("追问", systemImage: "quote.bubble")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(elevatedSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(subtleBorder, lineWidth: 0.85))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("wumind.turn.quote")
        }

        if let onCompare {
            Button(action: onCompare) {
                Label("对比", systemImage: "rectangle.split.2x1")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DS.Palette.accent)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(DS.Palette.accent.opacity(0.11), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("对比/复核")
            .accessibilityIdentifier("wumind.turn.compare")
        }

        if let onEditAndBranch {
            Button(action: onEditAndBranch) {
                Label("改问", systemImage: "pencil.line")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(elevatedSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(subtleBorder, lineWidth: 0.85))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("wumind.turn.editBranch")
        }

        if isLast {
            Button(action: onRegenerate) {
                Label("重答", systemImage: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(elevatedSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(subtleBorder, lineWidth: 0.85))
            }
            .buttonStyle(.plain)
            .accessibilityHint("重新发送请求，可能产生费用。")
        }

        if hasDetails {
            Button {
                showTurnDetails = true
            } label: {
                Label("详情", systemImage: "info.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(elevatedSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(subtleBorder, lineWidth: 0.85))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看回复详情与用量")
            .accessibilityIdentifier("wumind.turn.details")
        }
    }

    var body: some View {
        Group {
            if footerSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) { actions }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) { actions }
                }
            }
        }
        .padding(.top, 2)
        .sheet(isPresented: $showTurnDetails) {
            NavigationStack {
                List {
                    if let channelInfo = turn.actualChannelLabel, !channelInfo.isEmpty {
                        let allowVerifiedBadge = WuMindToolTruthfulnessPolicy.canShowCapabilityVerifiedBadge(
                            baseBadge: turn.modelCapabilityBadge,
                            agentCitations: turn.agentCitations ?? [],
                            failureNotices: turn.toolFailureNotices ?? []
                        )
                        Section {
                            LabeledContent("实际通道", value: channelInfo)
                            if allowVerifiedBadge, let badge = turn.modelCapabilityBadge, !badge.isEmpty {
                                LabeledContent("能力状态") {
                                    Text(badge)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(badge == "目录可见" ? DS.Palette.warning : DS.Palette.success)
                                }
                            }
                        }
                    }

                    if let trace = turn.callTrace {
                        Section("性能与路由") {
                            Text(trace.modelDiagnosticSummary)
                                .font(.body.weight(.medium))
                                .textSelection(.enabled)
                            LabeledContent("路由", value: trace.upstreamRoute)
                            Text(trace.timing.compactSummary)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("wumind.turn.latencyMetrics")
                        }
                    } else if turn.firstTokenMs != nil || turn.totalLatencyMs != nil {
                        Section("响应耗时") {
                            if let ttft = turn.firstTokenMs {
                                LabeledContent("首字延迟", value: ttft < 1000 ? "\(ttft) ms" : String(format: "%.1f s", Double(ttft) / 1000.0))
                            }
                            if let total = turn.totalLatencyMs {
                                LabeledContent("总耗时", value: total < 1000 ? "\(total) ms" : String(format: "%.1f s", Double(total) / 1000.0))
                                    .accessibilityIdentifier("wumind.turn.latencyMetrics")
                            }
                        }
                    }

                    if let cost = turn.costYuan {
                        let inTok = turn.promptTokens ?? 0
                        let outTok = (turn.completionTokens ?? 0) + (turn.reasoningTokens ?? 0)
                        Section("用量与结算") {
                            LabeledContent("输入 Token", value: WuMindAccountStatus.formatTokens(inTok))
                            LabeledContent("输出 Token", value: WuMindAccountStatus.formatTokens(outTok))
                            LabeledContent("本轮扣费", value: "¥\(String(format: "%.4f", cost))")
                            Button {
                                showTurnDetails = false
                                onOpenWallet()
                            } label: {
                                Label("查看钱包余额与流水", systemImage: "creditcard")
                                    .foregroundStyle(DS.Palette.accent)
                            }
                        }
                    }

                    if !turn.reasoning.isEmpty {
                        Section {
                            Button {
                                onCopy(turn.reasoning)
                                showTurnDetails = false
                            } label: {
                                Label("复制思考过程", systemImage: "brain")
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .navigationTitle("回复详情")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { showTurnDetails = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}

private struct WuMindTurnStoppedFooterView: View {
    let turn: WuMindTurn
    let isLast: Bool
    let onRetryPrompt: (String) -> Void
    let onRegenerate: () -> Void
    let onRecoverTask: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let stopSuffix = turn.callTrace?.timing.stopLatencyMs.map { " · 停止响应 \($0)ms" } ?? ""
            Text("已停止生成（未完成片段不会带入下一轮上下文\(stopSuffix)）。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let onRecoverTask, turn.answer.isEmpty {
                Button("查询原任务结果（不重提）", action: onRecoverTask)
                    .font(.caption.weight(.bold))
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .accessibilityIdentifier("wumind.turn.recoverTaskStopped")
            }
            if isLast {
                HStack(spacing: 8) {
                    Button("重新生成", action: onRegenerate)
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                    Button("放回输入框") { onRetryPrompt(turn.question) }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                }
            }
        }
    }
}

private struct WuMindTurnFailedFooterView: View {
    let turn: WuMindTurn
    let message: String
    let isLast: Bool
    let onRetryPrompt: (String) -> Void
    let onRegenerate: () -> Void
    let onManageKey: () -> Void
    let onOpenWallet: () -> Void
    let onRecoverTask: (() -> Void)?

    var body: some View {
        let terminalProviderFailure = ["model_refused", "provider_key_disabled"].contains(turn.callTrace?.failureCode ?? "")
        VStack(alignment: .leading, spacing: 8) {
            if let stage = turn.failureStage, !stage.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "scope")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("失败阶段：\(stage)")
                        .font(.caption2.weight(.bold))
                    if let ch = turn.actualChannelLabel, !ch.isEmpty {
                        Text("· \(ch)")
                            .font(.caption2)
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(DS.Palette.danger.opacity(0.9))
            }
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(DS.Palette.danger)
            if let onRecoverTask, !terminalProviderFailure {
                Button("查询原任务结果（不重提）", action: onRecoverTask)
                    .font(.caption.weight(.bold))
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .accessibilityIdentifier("wumind.turn.recoverTask")
            }
            if isLast {
                HStack(spacing: 8) {
                    if !terminalProviderFailure {
                        Button("立即重试发送", action: onRegenerate)
                            .font(.caption.weight(.bold))
                            .buttonStyle(.borderedProminent)
                            .tint(.indigo)
                            .accessibilityIdentifier("wumind.turn.retryNow")
                    }
                    Button("放回输入框") { onRetryPrompt(turn.question) }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                }
            }
            if message.contains("余额不足") || message.contains("充值") || message.contains("网关") {
                Button("查看钱包 / 兑换码", action: onOpenWallet)
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
            } else if message.contains("Key") || message.contains("密钥") || message.contains("余额") {
                Button("管理 API Key", action: onManageKey)
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .background(DS.Palette.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct WuMindTurnComparisonCardView: View {
    @Environment(\.dynamicTypeSize) private var comparisonSize
    let turn: WuMindTurn
    let comp: WuMindComparisonResult
    let horizontalSizeClass: UserInterfaceSizeClass?
    let elevatedSurface: Color
    let subtleBorder: Color
    @Binding var showingPrimaryInCompactCompare: Bool
    let onCopy: (String) -> Void
    let onAdoptComparison: ((UUID) -> Void)?

    var body: some View {
        let compProvider = WuMindProvider(rawValue: comp.providerRaw) ?? .openAI
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: comp.mode == .crossReview ? "checkmark.shield.fill" : "rectangle.split.2x1.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(compProvider.brandColor, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text("\(comp.mode.title) · \(comp.modelLabel)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        if comp.adopted {
                            Text("已采纳")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.teal, in: Capsule())
                        }
                    }
                    Text(comp.channelLabel + (comp.costYuan.map { String(format: " · 扣费 ¥%.4f", $0) } ?? ""))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }

            if horizontalSizeClass == .regular && !comparisonSize.isAccessibilitySize && comp.mode == .independentCompare {
                // iPad / wide viewport: true side-by-side comparison!
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("主答 · \(turn.modelLabel)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(turn.provider.brandColor)
                        WuMindMarkdownView(
                            text: turn.answer,
                            isStreaming: false,
                            elevatedSurface: elevatedSurface,
                            subtleBorder: subtleBorder,
                            onCopyCode: onCopy
                        )
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(elevatedSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("并排对比 · \(comp.modelLabel)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(compProvider.brandColor)
                        WuMindMarkdownView(
                            text: comp.answer,
                            isStreaming: false,
                            elevatedSurface: elevatedSurface,
                            subtleBorder: subtleBorder,
                            onCopyCode: onCopy
                        )
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(compProvider.brandColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            } else {
                if comp.mode == .independentCompare {
                    let buttons = comparisonSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                        : AnyLayout(HStackLayout(spacing: 6))
                    buttons {
                        Button {
                            showingPrimaryInCompactCompare = false
                        } label: {
                            Text("\(comp.modelLabel)（对比版）")
                                .font(.caption2.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 44)
                                .background(!showingPrimaryInCompactCompare ? compProvider.brandColor.opacity(0.16) : Color.clear, in: Capsule())
                                .foregroundStyle(!showingPrimaryInCompactCompare ? compProvider.brandColor : .secondary)
                        }
                        .buttonStyle(.plain)
                        Button {
                            showingPrimaryInCompactCompare = true
                        } label: {
                            Text("\(turn.modelLabel)（主答）")
                                .font(.caption2.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 44)
                                .background(showingPrimaryInCompactCompare ? turn.provider.brandColor.opacity(0.16) : Color.clear, in: Capsule())
                                .foregroundStyle(showingPrimaryInCompactCompare ? turn.provider.brandColor : .secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(3)
                    .background(elevatedSurface, in: Capsule())
                }

                WuMindMarkdownView(
                    text: (comp.mode == .independentCompare && showingPrimaryInCompactCompare) ? turn.answer : comp.answer,
                    isStreaming: false,
                    elevatedSurface: elevatedSurface,
                    subtleBorder: subtleBorder,
                    onCopyCode: onCopy
                )
            }

            HStack(spacing: 8) {
                Button { onCopy(comp.answer) } label: {
                    Label("复制复核内容", systemImage: "doc.on.doc")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(elevatedSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(subtleBorder, lineWidth: 0.8))
                }
                .buttonStyle(.plain)

                if let onAdoptComparison {
                    Button {
                        onAdoptComparison(comp.id)
                    } label: {
                        Label(comp.adopted ? "已采纳此版" : "采纳复核结论", systemImage: comp.adopted ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(comp.adopted ? .white : .teal)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(comp.adopted ? Color.teal : Color.teal.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(compProvider.brandColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(compProvider.brandColor.opacity(0.28), lineWidth: 1))
    }
}

private struct WuMindTurnDisclosureLabel: View {
    let title: String
    let expanded: Bool
    var loading: Bool = false
    let disclosureSize: CGFloat

    var body: some View {
        HStack(spacing: 7) {
            if loading { ProgressView().controlSize(.mini) }
            Text(title)
                .font(.system(size: disclosureSize))
                .monospacedDigit()
            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 10, weight: .medium))
                .accessibilityHidden(true)
        }
        .foregroundStyle(.secondary)
        .frame(minHeight: 36, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct WuMindTurnAnswerBlockView: View {
    let turn: WuMindTurn
    let liveAnswer: WuMindStreamingAnswer?
    let isGenerating: Bool
    let streamSmoothMode: Bool
    let messageSize: CGFloat
    let disclosureSize: CGFloat
    let streamingBodySize: CGFloat
    let elevatedSurface: Color
    let subtleBorder: Color
    @Binding var answerExpansionOverride: Bool?
    let onCopy: (String) -> Void

    var body: some View {
        let longAnswer = (!isGenerating || !streamSmoothMode) && WuMindTranscriptPresentation.shouldFoldAnswer(turn.answer)
        let expanded = answerExpansionOverride ?? true
        VStack(alignment: .leading, spacing: 8) {
            if !expanded {
                Button {
                    answerExpansionOverride = true
                } label: {
                    WuMindTurnDisclosureLabel(
                        title: "展开回复",
                        expanded: false,
                        disclosureSize: disclosureSize
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("wumind.answer.toggle")
                .accessibilityValue("已收起")
            }
            if expanded {
                if let liveAnswer, streamSmoothMode || longAnswer, !liveAnswer.completeBlocks.isEmpty {
                    // Sealed blocks (>= 768 bytes each) never change again, so only the
                    // short tail is typeset on a stream tick. One Text holding the whole
                    // reply is laid out again in full on every tick: with ~25 KB on screen
                    // UI queries went from ~0.1 s to 5-10 s and the jump to the latest
                    // reply timed out (WuMind Layout Check on iPad: run 46086325159
                    // passed with blocks, 46088987407 failed with the single Text).
                    // Completed replies still use the normal Markdown renderer below.
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(liveAnswer.completeBlocks.indices, id: \.self) { index in
                            Text(verbatim: liveAnswer.completeBlocks[index])
                        }
                        Text(verbatim: liveAnswer.tail.isEmpty ? "\u{200B}" : liveAnswer.tail)
                    }
                    .font(.system(size: streamingBodySize)).lineSpacing(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("wumind.answer.full")
                } else {
                    WuMindMarkdownView(
                        text: turn.answer,
                        isStreaming: isGenerating && (streamSmoothMode || longAnswer),
                        elevatedSurface: elevatedSurface,
                        subtleBorder: subtleBorder,
                        onCopyCode: onCopy
                    )
                    .accessibilityIdentifier("wumind.answer.full")
                }
            } else {
                Text(WuMindTranscriptPresentation.answerPreview(turn.answer))
                    .font(.system(size: messageSize))
                    .foregroundStyle(.primary)
                    .lineSpacing(5)
                    .lineLimit(3)
                    .accessibilityIdentifier("wumind.answer.preview")
            }
        }
    }
}

private struct WuMindTurnThinkingBlockView: View {
    let turn: WuMindTurn
    let isGenerating: Bool
    let isCurrentlyThinking: Bool
    let liveElapsedSeconds: Int
    let disclosureSize: CGFloat
    let subtleBorder: Color
    @Binding var thinkingExpanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                thinkingExpanded.toggle()
            } label: {
                WuMindTurnDisclosureLabel(
                    title: isCurrentlyThinking ? "思考中 · \(max(1, liveElapsedSeconds)) 秒" : "思考结果",
                    expanded: thinkingExpanded,
                    loading: isCurrentlyThinking,
                    disclosureSize: disclosureSize
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("wumind.thinking.toggle")
            .accessibilityValue(thinkingExpanded ? "已展开" : "已收起")

            if thinkingExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    if let seconds = turn.reasoningSeconds, seconds.isFinite {
                        Text("用时 \(max(1, Int(seconds.rounded()))) 秒")
                            .font(.caption.monospacedDigit())
                    }
                    if turn.reasoning.isEmpty {
                        Text("等待思考内容…")
                    } else if isGenerating {
                        Text(turn.reasoning)
                    } else {
                        Text(turn.reasoning).textSelection(.enabled)
                    }
                }
                .font(.system(size: disclosureSize))
                .lineSpacing(5)
                .foregroundStyle(.secondary)
                .padding(.leading, 11)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    Rectangle().fill(subtleBorder).frame(width: 1)
                }
            }
        }
    }
}

// MARK: - Rich Markdown & Styled Code Block Renderer (60 FPS Streaming Fast-Path + Cached Rich Path)

@MainActor
private final class WuMindRichSegmentBox {
    let sourceText: String
    let segments: [WuMindRichContentParser.Segment]
    init(sourceText: String, segments: [WuMindRichContentParser.Segment]) {
        self.sourceText = sourceText
        self.segments = segments
    }
}

@MainActor
private enum WuMindRichSegmentCache {
    private static let cache: NSCache<NSString, WuMindRichSegmentBox> = {
        let c = NSCache<NSString, WuMindRichSegmentBox>()
        c.countLimit = 80
        return c
    }()

    static func segments(for text: String) -> [WuMindRichContentParser.Segment] {
        let key = "\(text.utf8.count):\(text.hashValue)" as NSString
        if let hit = cache.object(forKey: key), hit.sourceText == text {
            return hit.segments
        }
        let parsed = WuMindRichContentParser.splitSegments(text)
        cache.setObject(WuMindRichSegmentBox(sourceText: text, segments: parsed), forKey: key)
        return parsed
    }
}

private struct WuMindMarkdownView: View {
    let text: String
    let isStreaming: Bool
    let elevatedSurface: Color
    let subtleBorder: Color
    let onCopyCode: (String) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var proseSize = 16.0

    private var proseFont: Font { .system(size: proseSize) }
    private var inlineCodeTint: Color {
        colorScheme == .dark ? Color(red: 1, green: 0.52, blue: 0.25) : Color(red: 0.62, green: 0.22, blue: 0.045)
    }

    private enum RichSegmentKind {
        case divider
        case heading(level: Int, text: String)
        case quote(String)
        case bullet(String)
        case numbered(index: String, text: String)
        case paragraph(String)
    }

    private struct RichSegment: Identifiable {
        let id: Int
        let kind: RichSegmentKind
    }

    @State private var canvasPayload: CodeCanvasPayload? = nil

    private struct CodeCanvasPayload: Identifiable {
        let id = UUID()
        let language: String
        let code: String
    }

    private func isPreviewableLanguage(_ language: String) -> Bool {
        ["html", "htm", "svg", "xml", "css", "js", "javascript"].contains(language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    var body: some View {
        Group {
            if isStreaming {
                Text(text)
                    .font(proseFont)
                    .foregroundStyle(.primary)
                    .lineSpacing(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let segments = WuMindRichSegmentCache.segments(for: text)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                        switch segment {
                        case .prose(let prose):
                            richProseView(prose)
                        case .code(let lang, let code):
                            codeCard(language: lang, code: code, selectable: true)
                        case .displayMath(let latex, let pretty):
                            WuMindMathBlockView(
                                latex: latex,
                                pretty: pretty,
                                elevatedSurface: elevatedSurface,
                                subtleBorder: subtleBorder,
                                onCopy: onCopyCode
                            )
                        case .mermaid(let source, let diagram):
                            WuMindMermaidDiagramView(
                                source: source,
                                diagram: diagram,
                                elevatedSurface: elevatedSurface,
                                subtleBorder: subtleBorder,
                                onCopy: onCopyCode
                            )
                        case .table(let headers, let rows):
                            WuMindMarkdownTableView(
                                headers: headers,
                                rows: rows,
                                elevatedSurface: elevatedSurface,
                                subtleBorder: subtleBorder
                            )
                        }
                    }
                }
            }
        }
        .sheet(item: $canvasPayload) { payload in
            WuMindCodeCanvasSheet(
                language: payload.language,
                code: payload.code,
                onCopy: onCopyCode
            )
        }
    }

    private func codeCard(language: String, code: String, selectable: Bool) -> some View {
        let lineCount = max(1, code.components(separatedBy: "\n").count)
        let obsidianBg = Color(red: 0.085, green: 0.098, blue: 0.13)
        let obsidianHeader = Color(red: 0.125, green: 0.142, blue: 0.185)
        let previewable = isPreviewableLanguage(language)
        let highlighted = WuMindCodeSyntaxHighlighter.highlight(code, language: language)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle().fill(Color.red.opacity(0.75)).frame(width: 7, height: 7)
                    Circle().fill(Color.yellow.opacity(0.75)).frame(width: 7, height: 7)
                    Circle().fill(Color.green.opacity(0.75)).frame(width: 7, height: 7)
                }
                Text(language.isEmpty ? "CODE" : language.uppercased())
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.82))
                Text("· \(lineCount) 行")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.45))
                Spacer()
                Button {
                    canvasPayload = CodeCanvasPayload(language: language, code: code)
                } label: {
                    Label(previewable ? "预览" : "画布", systemImage: previewable ? "play.rectangle.fill" : "rectangle.expand.vertical")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(DS.Palette.accent.opacity(previewable ? 0.55 : 0.25), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(previewable ? "在画布中预览代码" : "打开代码画布")
                Button { onCopyCode(code) } label: {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Color.white.opacity(0.11), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制代码")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(obsidianHeader)

            ScrollView(.horizontal, showsIndicators: false) {
                if selectable {
                    Text(highlighted)
                        .font(.system(size: 13.2, design: .monospaced))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .padding(13)
                        .fixedSize(horizontal: true, vertical: false)
                } else {
                    Text(highlighted)
                        .font(.system(size: 13.2, design: .monospaced))
                        .lineSpacing(4)
                        .padding(13)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .background(obsidianBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// Zero-jank streaming renderer: groups text into ~1,200-char chunks using native `Text` without
    /// running O(N^2) `AttributedString(markdown:)` or `textSelection` layout on every incoming delta.
    private func richProseView(_ raw: String) -> some View {
        let segments = parseRichSegments(raw)
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(segments) { segment in
                switch segment.kind {
                case .divider:
                    Rectangle()
                        .fill(subtleBorder)
                        .frame(height: 1)
                        .padding(.vertical, 6)
                case .heading(let level, let headingText):
                    markdownText(headingText)
                        .font(.system(size: proseSize + (level == 1 ? 5 : level == 2 ? 2 : 0), weight: .semibold))
                        .lineSpacing(4)
                        .padding(.top, 5)
                        .accessibilityAddTraits(.isHeader)
                case .quote(let quoteText):
                    markdownText(quoteText)
                        .font(proseFont)
                        .foregroundStyle(.secondary)
                        .lineSpacing(5)
                        .padding(.leading, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(subtleBorder).frame(width: 1)
                        }
                case .bullet(let bulletText):
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text("•")
                            .font(.system(size: proseSize * 0.77))
                            .frame(minWidth: 12)
                            .accessibilityHidden(true)
                        markdownText(bulletText)
                            .font(proseFont)
                            .lineSpacing(5)
                    }
                case .numbered(let index, let itemText):
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text("\(index).")
                            .font(proseFont.monospacedDigit())
                        markdownText(itemText)
                            .font(proseFont)
                            .lineSpacing(5)
                    }
                case .paragraph(let bodyText):
                    markdownText(bodyText)
                        .font(proseFont)
                        .lineSpacing(5)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chunkForStreaming(_ source: String) -> [String] {
        let paragraphs = source.components(separatedBy: "\n\n")
        var result: [String] = []
        var buffer = ""
        for para in paragraphs {
            let trimmed = para.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if !buffer.isEmpty && buffer.count + trimmed.count > 1_200 {
                result.append(buffer)
                buffer = trimmed
            } else {
                buffer = buffer.isEmpty ? trimmed : (buffer + "\n\n" + trimmed)
            }
        }
        if !buffer.isEmpty {
            result.append(buffer)
        }
        return result.isEmpty ? [source] : result
    }

    private func parseNumberedPrefix(_ trimmed: String) -> (index: String, body: String)? {
        guard let dot = trimmed.firstIndex(of: ".") else { return nil }
        let prefix = trimmed[..<dot]
        guard !prefix.isEmpty, prefix.count <= 3, prefix.allSatisfy(\.isNumber) else { return nil }
        let afterDot = trimmed.index(after: dot)
        guard afterDot < trimmed.endIndex, trimmed[afterDot] == " " else { return nil }
        let body = String(trimmed[trimmed.index(after: afterDot)...]).trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty else { return nil }
        return (String(prefix), body)
    }

    private func parseRichSegments(_ raw: String) -> [RichSegment] {
        var segments: [RichSegment] = []
        var paragraphBuffer: [String] = []

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = paragraphBuffer.joined(separator: "\n")
            paragraphBuffer.removeAll(keepingCapacity: true)
            segments.append(RichSegment(id: segments.count, kind: .paragraph(joined)))
        }

        for rawLine in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flushParagraph()
            } else if trimmed == "---" || trimmed == "***" {
                flushParagraph()
                segments.append(RichSegment(id: segments.count, kind: .divider))
            } else if trimmed.hasPrefix("### ") {
                flushParagraph()
                segments.append(RichSegment(id: segments.count, kind: .heading(level: 3, text: String(trimmed.dropFirst(4)))))
            } else if trimmed.hasPrefix("## ") {
                flushParagraph()
                segments.append(RichSegment(id: segments.count, kind: .heading(level: 2, text: String(trimmed.dropFirst(3)))))
            } else if trimmed.hasPrefix("# ") {
                flushParagraph()
                segments.append(RichSegment(id: segments.count, kind: .heading(level: 1, text: String(trimmed.dropFirst(2)))))
            } else if trimmed.hasPrefix("> ") {
                flushParagraph()
                segments.append(RichSegment(id: segments.count, kind: .quote(String(trimmed.dropFirst(2)))))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                flushParagraph()
                segments.append(RichSegment(id: segments.count, kind: .bullet(String(trimmed.dropFirst(2)))))
            } else if let num = parseNumberedPrefix(trimmed) {
                flushParagraph()
                segments.append(RichSegment(id: segments.count, kind: .numbered(index: num.index, text: num.body)))
            } else {
                paragraphBuffer.append(line)
            }
        }
        flushParagraph()
        return segments
    }

    private static let maxInlineCacheEntries = 180
    @MainActor private static var inlineMarkdownCache: [String: AttributedString] = [:]
    @MainActor private static var inlineMarkdownOrder: [String] = []

    @MainActor
    private func markdownText(_ source: String) -> Text {
        let key = "\(source.utf8.count)|\(source.hashValue)"
        if let cached = Self.inlineMarkdownCache[key] {
            var copy = cached
            let codeRanges = copy.runs.compactMap { run in
                run[AttributeScopes.FoundationAttributes.InlinePresentationIntentAttribute.self]?.contains(.code) == true ? run.range : nil
            }
            for range in codeRanges {
                copy[range][AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = inlineCodeTint
            }
            return Text(copy)
        }
        if var attributed = try? AttributedString(
            markdown: source,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            if Self.inlineMarkdownOrder.count >= Self.maxInlineCacheEntries, let oldest = Self.inlineMarkdownOrder.first {
                Self.inlineMarkdownOrder.removeFirst()
                Self.inlineMarkdownCache.removeValue(forKey: oldest)
            }
            Self.inlineMarkdownCache[key] = attributed
            Self.inlineMarkdownOrder.append(key)

            let codeRanges = attributed.runs.compactMap { run in
                run[AttributeScopes.FoundationAttributes.InlinePresentationIntentAttribute.self]?.contains(.code) == true ? run.range : nil
            }
            for range in codeRanges {
                attributed[range][AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = inlineCodeTint
            }
            return Text(attributed)
        }
        return Text(source)
    }


}

// MARK: - Dual-Model Comparison / Cross-Review Picker Sheet

struct WuMindCompareTurnSheet: View {
    @ObservedObject var store: WuMindStore
    let conversationID: UUID
    let turn: WuMindTurn
    let onOpenModelHub: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var mode: WuMindComparisonResult.Mode = .crossReview
    @State private var runningTargetID: String? = nil
    @State private var selectedTarget: WuMindStore.ComparisonTarget?
    @Environment(\.dynamicTypeSize) private var choiceSize
    @State private var errorMessage: String? = nil

    private var targets: [WuMindStore.ComparisonTarget] {
        store.availableComparisonTargets(excludingModelLabel: turn.modelLabel)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("对比模式", selection: $mode) {
                        ForEach(WuMindComparisonResult.Mode.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .studioChoiceStyle()
                    Text(mode.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("对比方式")
                }

                Section {
                    if targets.isEmpty {
                        AppEmptyStateCard(
                            icon: "text.bubble", title: "没有可选的第二个模型",
                            message: "在模型中心查看通道和可用模型。",
                            actionTitle: "打开模型中心", action: onOpenModelHub
                        )
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(targets) { target in
                            Button {
                                selectedTarget = target
                            } label: {
                                let layout = choiceSize.isAccessibilitySize
                                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                    : AnyLayout(HStackLayout(spacing: 10))
                                layout {
                                    Image(systemName: target.provider.iconName)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 28, height: 28)
                                        .background(target.provider.brandColor, in: Circle())
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(target.displayName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(target.channelLabel + (target.priceNote.map { " · \($0)" } ?? ""))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer()
                                    if runningTargetID == target.id {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Text(mode == .crossReview ? "开始复核" : "并排对比")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.indigo)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4)
                                            .background(Color.indigo.opacity(0.11), in: Capsule())
                                    }
                                }
                            }
                            .disabled(runningTargetID != nil)
                        }
                    }
                } header: {
                    Text("第二个模型")
                } footer: {
                    Text("主答模型：\(turn.modelLabel)。复核或对比结果会直接附在本轮对话卡片下，清晰展示共识、依据与分歧，不会覆盖原回答。")
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(DS.Palette.danger)
                    }
                }
            }
            .appList()
            .alert(item: $selectedTarget) { target in
                let data = mode == .crossReview ? "本轮问题、主答和共享材料" : "本轮问题及近期对话"
                let channel = store.destinationLabel(for: target.channel, provider: target.provider)
                let price = target.priceNote ?? "本次调用可能产生费用。"
                return Alert(title: Text("使用 \(target.displayName) 进行\(mode.title)？"),
                             message: Text("将通过\(channel)发送\(data)及相关指令。\n\(price)"),
                             primaryButton: .default(Text("确认发送")) {
                                 guard targets.contains(target) else {
                                     errorMessage = "模型或价格已变化，请重新选择。"
                                     return
                                 }
                                 runCompare(target)
                             },
                             secondaryButton: .cancel(Text("取消")))
            }
            .onChange(of: store.currentStorageOwnerID) { _ in selectedTarget = nil; dismiss() }
            .navigationTitle("同题对比与交叉复核")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func runCompare(_ target: WuMindStore.ComparisonTarget) {
        guard runningTargetID == nil else { return }
        runningTargetID = target.id
        errorMessage = nil
        let selectedMode = mode
        Task { @MainActor in
            defer { runningTargetID = nil }
            do {
                _ = try await store.runModelComparison(
                    conversationID: conversationID,
                    turnID: turn.id,
                    mode: selectedMode,
                    target: target
                )
                Haptics.success()
                ToastCenter.shared.show("已完成 \(target.displayName) \(selectedMode.title)", style: .success)
                dismiss()
            } catch {
                errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                Haptics.warning()
            }
        }
    }
}

// MARK: - Thread-Shared Cross-Model Materials Manager Sheet

struct WuMindSharedMaterialsSheet: View {
    @ObservedObject var store: WuMindStore
    let conversation: WuMindConversation
    @Environment(\.dismiss) private var dismiss

    @State private var pendingRemoval: WuMindThreadMaterial?

    private var materials: [WuMindThreadMaterial] {
        store.conversations.first(where: { $0.id == conversation.id })?.sharedMaterials ?? []
    }

    var body: some View {
        NavigationStack {
            List {
                if materials.isEmpty {
                    AppEmptyStateCard(icon: "doc.on.doc", title: "暂无共享资料", message: "从聊天输入栏上传文件，同一对话的后续模型也能使用。")
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(materials) { item in
                            HStack(spacing: 10) {
                                Image(systemName: "doc.text.fill")
                                    .foregroundStyle(.indigo)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.filename)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .privacySensitive()
                                        .font(.subheadline.weight(.semibold))
                                    Text("\(item.summaryBadge) · \(item.extractedText.count) 字已提取")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    pendingRemoval = item
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 48, height: 48)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("移除 \(item.filename)")
                            }
                        }
                    } header: {
                        Text("共享文件（\(materials.count)）")
                    } footer: {
                        Text("切换模型或发起模型复核时，当前对话会继续使用这些文件。移除文件后，后续对话不再附带。")
                    }
                }
            }
            .appList()
            .confirmationDialog("移除共享资料？", isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ), titleVisibility: .visible, presenting: pendingRemoval) { item in
                Button("移除", role: .destructive) {
                    store.removeSharedMaterial(item.id, from: conversation.id)
                }
                Button("取消", role: .cancel) {}
            } message: { item in
                Text("「\(item.filename)」将不再随本对话后续请求发送。已发送的内容无法撤回。")
            }
            .navigationTitle("对话共享资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

/// Archived Conversations management view (`⋯ → 已归档`).
/// Supports searching archived threads, opening them to read/continue with all messages & attachments intact,
/// and unarchiving back into the main list at their original `updatedAt` sort order with zero duplicates.
struct WuMindArchivedConversationsSheet: View {
    @ObservedObject var store: WuMindStore
    let onOpenConversation: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var archiveSize
    private var rowLayout: AnyLayout {
        archiveSize > .large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
    }
    @State private var searchText = ""

    private var filteredArchived: [WuMindConversation] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.archivedConversations }
        return store.archivedConversations.filter { convo in
            convo.title.localizedCaseInsensitiveContains(q)
                || convo.modelDisplayName.localizedCaseInsensitiveContains(q)
                || convo.turns.contains {
                    $0.question.localizedCaseInsensitiveContains(q)
                        || $0.answer.localizedCaseInsensitiveContains(q)
                }
        }
    }

    var body: some View {
        NavigationStack {
            let matches = filteredArchived
            Group {
                if matches.isEmpty {
                    AppEmptyStateCard(
                        icon: "archivebox",
                        title: searchText.isEmpty ? "暂无已归档对话" : "未找到匹配的对话",
                        message: searchText.isEmpty ? "在历史列表左滑或长按对话可将其归档。" : "试试其他标题、模型或消息内容。"
                    )
                    .padding(DS.Space.m)
                } else {
                    List {
                        Section {
                            ForEach(matches) { convo in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(alignment: .top, spacing: 10) {
                                        Image(systemName: "archivebox.fill")
                                            .font(.subheadline)
                                            .foregroundStyle(.indigo)
                                            .padding(.top, 2)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(convo.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .privacySensitive()
                                                .lineLimit(archiveSize.isAccessibilitySize ? nil : 2)
                                            HStack(spacing: 6) {
                                                Text(convo.modelDisplayName)
                                                Text("·")
                                                Text("\(convo.turns.count) 轮")
                                                let matCount = convo.sharedMaterials?.count ?? 0
                                                if matCount > 0 {
                                                    Text("·")
                                                    Text("\(matCount) 附件")
                                                }
                                            }
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            rowLayout {
                                                Text("原更新 \(convo.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                                if let archivedAt = convo.archivedAt {
                                                    Text("· 归档于 \(archivedAt.formatted(date: .abbreviated, time: .shortened))")
                                                }
                                            }
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                        }
                                        Spacer(minLength: 6)
                                    }

                                    rowLayout {
                                        Button {
                                            Haptics.tap()
                                            onOpenConversation(convo.id)
                                        } label: {
                                            Label("打开对话", systemImage: "bubble.left.and.bubble.right")
                                                .font(.caption.weight(.semibold))
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)

                                        Button {
                                            Haptics.tap()
                                            _ = store.unarchiveConversation(convo.id)
                                            ToastCenter.shared.show("已取消归档，已恢复至原位置", style: .success)
                                        } label: {
                                            Label("取消归档", systemImage: "tray.and.arrow.up")
                                                .font(.caption.weight(.semibold))
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(.indigo)
                                        .controlSize(.small)
                                        .accessibilityIdentifier("wumind.archived.unarchive")

                                        Spacer()
                                    }
                                    .padding(.top, 2)
                                }
                                .padding(.vertical, 4)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button {
                                        _ = store.unarchiveConversation(convo.id)
                                        ToastCenter.shared.show("已取消归档，已恢复至原位置", style: .success)
                                    } label: {
                                        Label("取消归档", systemImage: "tray.and.arrow.up")
                                    }
                                    .tint(.indigo)
                                }
                            }
                        } header: {
                            Text("已归档对话（\(matches.count)）")
                        } footer: {
                            Text("取消归档后，对话会按原更新时间回到历史列表。")
                        }
                    }
                    .appList()
                }
            }
            .searchable(text: $searchText, prompt: "搜索已归档对话")
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("已归档对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .accessibilityIdentifier("wumind.archived.sheet")
        }
    }
}

// MARK: - Conversation Outline Sheet & Printable PDF / Markdown Share Exporter

struct WuMindConversationOutlineSheet: View {
    let title: String
    let turns: [WuMindTurn]
    let onSelectTurn: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var term = ""
    @Environment(\.dynamicTypeSize) private var outlineSize
    private var matches: [(offset: Int, element: WuMindTurn)] {
        let query = term.trimmingCharacters(in: .whitespacesAndNewlines)
        return turns.enumerated().filter { row in
            query.isEmpty || row.element.question.localizedCaseInsensitiveContains(query)
                || row.element.modelLabel.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    let rows = matches
                    if rows.isEmpty {
                        Text(turns.isEmpty ? "当前对话还没有提问。" : "没有匹配的提问或模型。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(rows, id: \.element.id) { idx, turn in
                        Button {
                            Haptics.select()
                            onSelectTurn(turn.id)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Text("\(idx + 1)")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.indigo)
                                    .padding(.horizontal, 4)
                                    .frame(minWidth: 28, minHeight: 28)
                                    .background(Color.indigo.opacity(0.12), in: Capsule())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(turn.question)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .privacySensitive()
                                        .lineLimit(outlineSize.isAccessibilitySize ? nil : 3)
                                    HStack(spacing: 6) {
                                        Text(turn.modelLabel)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Text("·")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                        Text(turn.createdAt.formatted(date: .omitted, time: .shortened))
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 4)
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("wumind.outline.turn.\(idx)")
                    }
                } header: {
                    Text("\(title) · 共 \(turns.count) 轮")
                }
            }
            .appList()
            .searchable(text: $term, prompt: "查找提问或模型")
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("对话目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .accessibilityIdentifier("wumind.outline.sheet")
        }
    }
}

@MainActor
private enum WuMindConversationPDFExporter {
    static func renderPDF(html: String, title: String) -> URL? {
        let formatter = UIMarkupTextPrintFormatter(markupText: html)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(formatter, startingAtPageAt: 0)

        let pageRect = CGRect(x: 0, y: 0, width: 595.2, height: 841.8) // A4 points
        let printableRect = pageRect.insetBy(dx: 36, dy: 36)
        renderer.setValue(NSValue(cgRect: pageRect), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: printableRect), forKey: "printableRect")

        let pdfData = NSMutableData()
        UIGraphicsBeginPDFContextToData(pdfData, pageRect, nil)
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))
        for page in 0..<renderer.numberOfPages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: page, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()

        guard pdfData.length > 0 else { return nil }
        let safeName = title
            .replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let filename = "\(safeName.isEmpty ? "WUMIND-对话" : String(safeName.prefix(32))).pdf"
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        do {
            try pdfData.write(to: outURL, options: .atomic)
            return outURL
        } catch {
            return nil
        }
    }

    static func presentShareSheet(items: [Any]) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
            return
        }
        var presenter = root
        while let next = presenter.presentedViewController {
            presenter = next
        }
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            pop.sourceView = presenter.view
            pop.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            pop.permittedArrowDirections = []
        }
        presenter.present(vc, animated: true)
    }
}
