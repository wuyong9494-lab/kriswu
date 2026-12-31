import Combine
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Nominal Section Views for WuMindWorkspaceView
//
// Each major section and modifier group below is a concrete `View` or `ViewModifier`
// nominal type so Swift's runtime metadata decoder (`swift_getTypeByMangledName`) never
// has to recurse through a single monolithic nested generic `Body` type on real iPhone
// hardware (1 MB main-thread stack limit).

struct WuMindWorkspaceNavigationRoot: View {
    @ObservedObject var store: WuMindStore
    let draftState: WuMindComposerDraftState
    @ObservedObject var dictation: WuMindDictationController

    let isStandaloneFullScreen: Bool
    let canvasBackground: Color
    let elevatedSurface: Color
    let subtleBorder: Color
    let activeAccentColor: Color
    let colorScheme: ColorScheme
    let turns: [WuMindTurn]
    let lazyTranscriptTurns: ArraySlice<WuMindTurn>
    let liveTranscriptTail: WuMindTurn?
    let generating: Bool
    let generatingInCurrentConversation: Bool
    let usesBaselineStreamPresentation: Bool
    let usesNativeTranscriptGrowthAnchor: Bool
    let headerModelTitle: String
    let compactHeaderModelName: String
    let compactComposerModelTitle: String
    let composerPlaceholder: String
    let canManualCompact: Bool
    let baseContextTokens: Int
    let windowTokenBudget: Int
    let questionLimit: Int
    let bottomAnchor: String
    let filteredConversations: [WuMindConversation]
    let splitArtifactPreview: Bool

    @Binding var toolboxPath: [WuMindWorkspaceView.ToolboxDestination]
    @Binding var selectedMainTab: WuMindWorkspaceView.WuMindMainTab
    @Binding var drawerOpen: Bool
    @Binding var drawerSearch: String
    @Binding var includeArchivedInSearch: Bool
    @Binding var isTemporaryChat: Bool
    @Binding var temporaryElapsedSeconds: Int
    @Binding var importingAttachment: Bool
    @Binding var footageSource: WuMindFootageSource?
    @Binding var selectedChatBuild: WuMindChatBuild?
    @Binding var chatBuildPreview: WuMindLocalWork?
    @Binding var chatVideoStage: String?
    @Binding var scrollFollow: WuMindScrollFollowState
    @Binding var scrollToTurnID: UUID?
    @Binding var transcriptJumpRequest: Int
    @Binding var compactedBannerExpanded: Bool
    @Binding var regNameDraft: String
    let regBusy: Bool
    let regError: String?
    var composerFocused: FocusState<Bool>.Binding

    let onClose: (() -> Void)?
    let onReturnHome: (() -> Void)?
    let onHideDutyMode: (() -> Void)?
    let onRestoreDutyMode: (() -> Void)?
    let onDismissKeyboard: () -> Void
    let onOpenTool: (WuMindWorkspaceView.ToolboxDestination) -> Void
    let onSelectChatBuild: (WuMindChatBuild?) -> Void
    let onOpenModelHub: () -> Void
    let onToggleTemporaryChat: () -> Void
    let onExitTemporaryChat: () -> Void
    let onNewChat: () -> Void
    let onBackToWuMindHome: () -> Void
    let onOpenProjects: () -> Void
    let onOpenSchedules: () -> Void
    let onOpenSkills: () -> Void
    let onOpenInChatConnectors: () -> Void
    let onOpenWallet: () -> Void
    let onOpenSettings: () -> Void
    let onOpenSync: () -> Void
    let onOpenGitHub: () -> Void
    let onOpenSharedMaterials: () -> Void
    let onOpenArchivedSheet: () -> Void
    let onOpenOutlineSheet: () -> Void
    let onConfirmClearAll: () -> Void
    let onOpenRecentWork: (String) -> Void
    let onSubmitRegistration: () -> Void
    let onCopyText: (String) -> Void
    let onExportMarkdownFile: () -> Void
    let onExportPDF: () -> Void
    let onBuildConversationMarkdown: () -> String
    let onSelectSlashCommand: (WuMindSlashCommand) -> Void
    let onSelectMention: (WuMindComposerMentionItem) -> Void
    let onManualCompact: () -> Void
    let onOpenVoiceInput: () -> Void
    let onOpenRealtimeVoice: () -> Void
    let onStopGeneration: () -> Void
    let onRequestSend: () -> Void
    let onRegenerateQuestion: (String) -> Void
    let onManageKey: (WuMindProvider) -> Void
    let onCompareTurn: (WuMindTurn) -> Void
    let onEditAndBranchTurn: (WuMindTurn) -> Void
    let onArchiveConversation: (WuMindConversation) -> Void
    let onRenameConversation: (WuMindConversation) -> Void

    var body: some View {
        NavigationStack(path: $toolboxPath) {
            WuMindWorkspaceCanvasLayer(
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
                baseContextTokens: baseContextTokens,
                windowTokenBudget: windowTokenBudget,
                questionLimit: questionLimit,
                bottomAnchor: bottomAnchor,
                filteredConversations: filteredConversations,
                splitArtifactPreview: splitArtifactPreview,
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
                composerFocused: composerFocused,
                onClose: onClose,
                onReturnHome: onReturnHome,
                onHideDutyMode: onHideDutyMode,
                onRestoreDutyMode: onRestoreDutyMode,
                onDismissKeyboard: onDismissKeyboard,
                onOpenTool: onOpenTool,
                onSelectChatBuild: onSelectChatBuild,
                onOpenModelHub: onOpenModelHub,
                onToggleTemporaryChat: onToggleTemporaryChat,
                onExitTemporaryChat: onExitTemporaryChat,
                onNewChat: onNewChat,
                onBackToWuMindHome: onBackToWuMindHome,
                onOpenProjects: onOpenProjects,
                onOpenSchedules: onOpenSchedules,
                onOpenSkills: onOpenSkills,
                onOpenInChatConnectors: onOpenInChatConnectors,
                onOpenWallet: onOpenWallet,
                onOpenSettings: onOpenSettings,
                onOpenSync: onOpenSync,
                onOpenGitHub: onOpenGitHub,
                onOpenSharedMaterials: onOpenSharedMaterials,
                onOpenArchivedSheet: onOpenArchivedSheet,
                onOpenOutlineSheet: onOpenOutlineSheet,
                onConfirmClearAll: onConfirmClearAll,
                onOpenRecentWork: onOpenRecentWork,
                onSubmitRegistration: onSubmitRegistration,
                onCopyText: onCopyText,
                onExportMarkdownFile: onExportMarkdownFile,
                onExportPDF: onExportPDF,
                onBuildConversationMarkdown: onBuildConversationMarkdown,
                onSelectSlashCommand: onSelectSlashCommand,
                onSelectMention: onSelectMention,
                onManualCompact: onManualCompact,
                onOpenVoiceInput: onOpenVoiceInput,
                onOpenRealtimeVoice: onOpenRealtimeVoice,
                onStopGeneration: onStopGeneration,
                onRequestSend: onRequestSend,
                onRegenerateQuestion: onRegenerateQuestion,
                onManageKey: onManageKey,
                onCompareTurn: onCompareTurn,
                onEditAndBranchTurn: onEditAndBranchTurn,
                onArchiveConversation: onArchiveConversation,
                onRenameConversation: onRenameConversation
            )
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(action: onDismissKeyboard) {
                        HStack(spacing: 5) {
                            Image(systemName: "keyboard.chevron.compact.down")
                            Text("收起键盘")
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .accessibilityIdentifier("wumind.keyboard.dismiss")
                }
            }
            .observeTabRootNavigationDepth(tabID: "ext.wumind")
            .onChange(of: toolboxPath.count) { count in
                AppTabBarVisibility.shared.setTabPushed(count > 0, for: "ext.wumind")
            }
            .navigationDestination(for: WuMindWorkspaceView.ToolboxDestination.self) { dest in
                dest.page
                    .background(WuMindStudioTheme.cinemaBG)
                    .fontDesign(.default)
                    .toolbar(.visible, for: .navigationBar)
                    .toolbarBackground(WuMindStudioTheme.cinemaBG, for: .navigationBar)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}

private struct WuMindWorkspaceCanvasLayer: View {
    @ObservedObject var store: WuMindStore
    let draftState: WuMindComposerDraftState
    @ObservedObject var dictation: WuMindDictationController

    let isStandaloneFullScreen: Bool
    let canvasBackground: Color
    let elevatedSurface: Color
    let subtleBorder: Color
    let activeAccentColor: Color
    let colorScheme: ColorScheme
    let turns: [WuMindTurn]
    let lazyTranscriptTurns: ArraySlice<WuMindTurn>
    let liveTranscriptTail: WuMindTurn?
    let generating: Bool
    let generatingInCurrentConversation: Bool
    let usesBaselineStreamPresentation: Bool
    let usesNativeTranscriptGrowthAnchor: Bool
    let headerModelTitle: String
    let compactHeaderModelName: String
    let compactComposerModelTitle: String
    let composerPlaceholder: String
    let canManualCompact: Bool
    let baseContextTokens: Int
    let windowTokenBudget: Int
    let questionLimit: Int
    let bottomAnchor: String
    let filteredConversations: [WuMindConversation]
    let splitArtifactPreview: Bool

    @Binding var selectedMainTab: WuMindWorkspaceView.WuMindMainTab
    @Binding var drawerOpen: Bool
    @Binding var drawerSearch: String
    @Binding var includeArchivedInSearch: Bool
    @Binding var isTemporaryChat: Bool
    @Binding var temporaryElapsedSeconds: Int
    @Binding var importingAttachment: Bool
    @Binding var footageSource: WuMindFootageSource?
    @Binding var selectedChatBuild: WuMindChatBuild?
    @Binding var chatBuildPreview: WuMindLocalWork?
    @Binding var chatVideoStage: String?
    @Binding var scrollFollow: WuMindScrollFollowState
    @Binding var scrollToTurnID: UUID?
    @Binding var transcriptJumpRequest: Int
    @Binding var compactedBannerExpanded: Bool
    @Binding var regNameDraft: String
    let regBusy: Bool
    let regError: String?
    var composerFocused: FocusState<Bool>.Binding

    let onClose: (() -> Void)?
    let onReturnHome: (() -> Void)?
    let onHideDutyMode: (() -> Void)?
    let onRestoreDutyMode: (() -> Void)?
    let onDismissKeyboard: () -> Void
    let onOpenTool: (WuMindWorkspaceView.ToolboxDestination) -> Void
    let onSelectChatBuild: (WuMindChatBuild?) -> Void
    let onOpenModelHub: () -> Void
    let onToggleTemporaryChat: () -> Void
    let onExitTemporaryChat: () -> Void
    let onNewChat: () -> Void
    let onBackToWuMindHome: () -> Void
    let onOpenProjects: () -> Void
    let onOpenSchedules: () -> Void
    let onOpenSkills: () -> Void
    let onOpenInChatConnectors: () -> Void
    let onOpenWallet: () -> Void
    let onOpenSettings: () -> Void
    let onOpenSync: () -> Void
    let onOpenGitHub: () -> Void
    let onOpenSharedMaterials: () -> Void
    let onOpenArchivedSheet: () -> Void
    let onOpenOutlineSheet: () -> Void
    let onConfirmClearAll: () -> Void
    let onOpenRecentWork: (String) -> Void
    let onSubmitRegistration: () -> Void
    let onCopyText: (String) -> Void
    let onExportMarkdownFile: () -> Void
    let onExportPDF: () -> Void
    let onBuildConversationMarkdown: () -> String
    let onSelectSlashCommand: (WuMindSlashCommand) -> Void
    let onSelectMention: (WuMindComposerMentionItem) -> Void
    let onManualCompact: () -> Void
    let onOpenVoiceInput: () -> Void
    let onOpenRealtimeVoice: () -> Void
    let onStopGeneration: () -> Void
    let onRequestSend: () -> Void
    let onRegenerateQuestion: (String) -> Void
    let onManageKey: (WuMindProvider) -> Void
    let onCompareTurn: (WuMindTurn) -> Void
    let onEditAndBranchTurn: (WuMindTurn) -> Void
    let onArchiveConversation: (WuMindConversation) -> Void
    let onRenameConversation: (WuMindConversation) -> Void

    var body: some View {
        ZStack(alignment: .leading) {
            WuMindWorkspaceMainColumn(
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
                baseContextTokens: baseContextTokens,
                windowTokenBudget: windowTokenBudget,
                questionLimit: questionLimit,
                bottomAnchor: bottomAnchor,
                splitArtifactPreview: splitArtifactPreview,
                selectedMainTab: $selectedMainTab,
                drawerOpen: $drawerOpen,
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
                composerFocused: composerFocused,
                onClose: onClose,
                onReturnHome: onReturnHome,
                onDismissKeyboard: onDismissKeyboard,
                onOpenTool: onOpenTool,
                onSelectChatBuild: onSelectChatBuild,
                onOpenModelHub: onOpenModelHub,
                onToggleTemporaryChat: onToggleTemporaryChat,
                onExitTemporaryChat: onExitTemporaryChat,
                onNewChat: onNewChat,
                onBackToWuMindHome: onBackToWuMindHome,
                onOpenProjects: onOpenProjects,
                onOpenSchedules: onOpenSchedules,
                onOpenSkills: onOpenSkills,
                onOpenInChatConnectors: onOpenInChatConnectors,
                onOpenWallet: onOpenWallet,
                onOpenSettings: onOpenSettings,
                onOpenGitHub: onOpenGitHub,
                onOpenSharedMaterials: onOpenSharedMaterials,
                onOpenOutlineSheet: onOpenOutlineSheet,
                onOpenRecentWork: onOpenRecentWork,
                onCopyText: onCopyText,
                onExportMarkdownFile: onExportMarkdownFile,
                onExportPDF: onExportPDF,
                onBuildConversationMarkdown: onBuildConversationMarkdown,
                onSelectSlashCommand: onSelectSlashCommand,
                onSelectMention: onSelectMention,
                onManualCompact: onManualCompact,
                onOpenVoiceInput: onOpenVoiceInput,
                onOpenRealtimeVoice: onOpenRealtimeVoice,
                onStopGeneration: onStopGeneration,
                onRequestSend: onRequestSend,
                onRegenerateQuestion: onRegenerateQuestion,
                onManageKey: onManageKey,
                onCompareTurn: onCompareTurn,
                onEditAndBranchTurn: onEditAndBranchTurn
            )

            if drawerOpen {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture {
                        onDismissKeyboard()
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                            drawerOpen = false
                        }
                    }
                    .transition(.opacity)

                WuMindHistoryDrawerView(
                    store: store,
                    draftState: draftState,
                    filteredConversations: filteredConversations,
                    elevatedSurface: elevatedSurface,
                    subtleBorder: subtleBorder,
                    activeAccentColor: activeAccentColor,
                    isStandaloneFullScreen: isStandaloneFullScreen,
                    drawerOpen: $drawerOpen,
                    drawerSearch: $drawerSearch,
                    includeArchivedInSearch: $includeArchivedInSearch,
                    selectedMainTab: $selectedMainTab,
                    onClose: onClose,
                    onHideDutyMode: onHideDutyMode,
                    onRestoreDutyMode: onRestoreDutyMode,
                    onDismissKeyboard: onDismissKeyboard,
                    onOpenArchivedSheet: onOpenArchivedSheet,
                    onConfirmClearAll: onConfirmClearAll,
                    onOpenProjects: onOpenProjects,
                    onOpenSkills: onOpenSkills,
                    onOpenSchedules: onOpenSchedules,
                    onOpenWallet: onOpenWallet,
                    onOpenSync: onOpenSync,
                    onOpenSettings: onOpenSettings,
                    onOpenModelHub: onOpenModelHub,
                    onArchiveConversation: onArchiveConversation,
                    onRenameConversation: onRenameConversation
                )
                .transition(.move(edge: .leading))
                .zIndex(2)
            }

            // Mandatory WUMIND user registration gate for ALL users (internal duty staff & external users alike)
            if store.requiresWuMindRegistration {
                WuMindMandatoryRegistrationView(
                    store: store,
                    canvasBackground: canvasBackground,
                    regNameDraft: $regNameDraft,
                    regBusy: regBusy,
                    regError: regError,
                    onSubmit: onSubmitRegistration,
                    onReturnHome: onReturnHome,
                    onClose: onClose
                )
                .zIndex(5)
            }
        }
    }
}

private struct WuMindWorkspaceMainColumn: View {
    @ObservedObject var store: WuMindStore
    let draftState: WuMindComposerDraftState
    @ObservedObject var dictation: WuMindDictationController

    let isStandaloneFullScreen: Bool
    let canvasBackground: Color
    let elevatedSurface: Color
    let subtleBorder: Color
    let activeAccentColor: Color
    let colorScheme: ColorScheme
    let turns: [WuMindTurn]
    let lazyTranscriptTurns: ArraySlice<WuMindTurn>
    let liveTranscriptTail: WuMindTurn?
    let generating: Bool
    let generatingInCurrentConversation: Bool
    let usesBaselineStreamPresentation: Bool
    let usesNativeTranscriptGrowthAnchor: Bool
    let headerModelTitle: String
    let compactHeaderModelName: String
    let compactComposerModelTitle: String
    let composerPlaceholder: String
    let canManualCompact: Bool
    let baseContextTokens: Int
    let windowTokenBudget: Int
    let questionLimit: Int
    let bottomAnchor: String
    let splitArtifactPreview: Bool

    @Binding var selectedMainTab: WuMindWorkspaceView.WuMindMainTab
    @Binding var drawerOpen: Bool
    @Binding var isTemporaryChat: Bool
    @Binding var temporaryElapsedSeconds: Int
    @Binding var importingAttachment: Bool
    @Binding var footageSource: WuMindFootageSource?
    @Binding var selectedChatBuild: WuMindChatBuild?
    @Binding var chatBuildPreview: WuMindLocalWork?
    @Binding var chatVideoStage: String?
    @Binding var scrollFollow: WuMindScrollFollowState
    @Binding var scrollToTurnID: UUID?
    @Binding var transcriptJumpRequest: Int
    @Binding var compactedBannerExpanded: Bool
    var composerFocused: FocusState<Bool>.Binding

    let onClose: (() -> Void)?
    let onReturnHome: (() -> Void)?
    let onDismissKeyboard: () -> Void
    let onOpenTool: (WuMindWorkspaceView.ToolboxDestination) -> Void
    let onSelectChatBuild: (WuMindChatBuild?) -> Void
    let onOpenModelHub: () -> Void
    let onToggleTemporaryChat: () -> Void
    let onExitTemporaryChat: () -> Void
    let onNewChat: () -> Void
    let onBackToWuMindHome: () -> Void
    let onOpenProjects: () -> Void
    let onOpenSchedules: () -> Void
    let onOpenSkills: () -> Void
    let onOpenInChatConnectors: () -> Void
    let onOpenWallet: () -> Void
    let onOpenSettings: () -> Void
    let onOpenGitHub: () -> Void
    let onOpenSharedMaterials: () -> Void
    let onOpenOutlineSheet: () -> Void
    let onOpenRecentWork: (String) -> Void
    let onCopyText: (String) -> Void
    let onExportMarkdownFile: () -> Void
    let onExportPDF: () -> Void
    let onBuildConversationMarkdown: () -> String
    let onSelectSlashCommand: (WuMindSlashCommand) -> Void
    let onSelectMention: (WuMindComposerMentionItem) -> Void
    let onManualCompact: () -> Void
    let onOpenVoiceInput: () -> Void
    let onOpenRealtimeVoice: () -> Void
    let onStopGeneration: () -> Void
    let onRequestSend: () -> Void
    let onRegenerateQuestion: (String) -> Void
    let onManageKey: (WuMindProvider) -> Void
    let onCompareTurn: (WuMindTurn) -> Void
    let onEditAndBranchTurn: (WuMindTurn) -> Void

    var body: some View {
        VStack(spacing: 0) {
            WuMindTopBarView(
                store: store,
                canvasBackground: canvasBackground,
                elevatedSurface: elevatedSurface,
                subtleBorder: subtleBorder,
                headerModelTitle: headerModelTitle,
                compactHeaderModelName: compactHeaderModelName,
                generating: generating,
                isTemporaryChat: isTemporaryChat,
                hasTurns: !turns.isEmpty,
                selectedMainTab: selectedMainTab,
                onReturnHome: onReturnHome.map { back in
                    {
                        onDismissKeyboard()
                        Haptics.tap()
                        draftState.flushPersist()
                        store.flushSave()
                        back()
                    }
                },
                onToggleDrawer: {
                    onDismissKeyboard()
                    Haptics.tap()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        drawerOpen.toggle()
                    }
                },
                onOpenModelHub: {
                    onDismissKeyboard()
                    Haptics.tap()
                    onOpenModelHub()
                },
                onToggleTemporaryChat: onToggleTemporaryChat,
                onNewChat: onNewChat,
                onBackToWuMindHome: onBackToWuMindHome,
                onClose: onClose.map { close in
                    {
                        onDismissKeyboard()
                        Haptics.tap()
                        store.flushSave()
                        close()
                    }
                }
            )
            #if DEBUG
            WuMindStreamQABar(store: store)
            #endif
            WuMindUpstreamNoticeBannerView(store: store)
            WuMindMainTabContentView(
                store: store,
                draftState: draftState,
                dictation: dictation,
                isStandaloneFullScreen: isStandaloneFullScreen,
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
                compactComposerModelTitle: compactComposerModelTitle,
                composerPlaceholder: composerPlaceholder,
                canManualCompact: canManualCompact,
                baseContextTokens: baseContextTokens,
                windowTokenBudget: windowTokenBudget,
                questionLimit: questionLimit,
                bottomAnchor: bottomAnchor,
                splitArtifactPreview: splitArtifactPreview,
                selectedMainTab: $selectedMainTab,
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
                composerFocused: composerFocused,
                onDismissKeyboard: onDismissKeyboard,
                onOpenTool: onOpenTool,
                onSelectChatBuild: onSelectChatBuild,
                onExitTemporaryChat: onExitTemporaryChat,
                onOpenProjects: onOpenProjects,
                onOpenSchedules: onOpenSchedules,
                onOpenSkills: onOpenSkills,
                onOpenInChatConnectors: onOpenInChatConnectors,
                onOpenWallet: onOpenWallet,
                onOpenModelHub: onOpenModelHub,
                onOpenSettings: onOpenSettings,
                onOpenGitHub: onOpenGitHub,
                onOpenSharedMaterials: onOpenSharedMaterials,
                onOpenOutlineSheet: onOpenOutlineSheet,
                onOpenRecentWork: onOpenRecentWork,
                onCopyText: onCopyText,
                onExportMarkdownFile: onExportMarkdownFile,
                onExportPDF: onExportPDF,
                onBuildConversationMarkdown: onBuildConversationMarkdown,
                onSelectSlashCommand: onSelectSlashCommand,
                onSelectMention: onSelectMention,
                onManualCompact: onManualCompact,
                onOpenVoiceInput: onOpenVoiceInput,
                onOpenRealtimeVoice: onOpenRealtimeVoice,
                onStopGeneration: onStopGeneration,
                onRequestSend: onRequestSend,
                onRegenerateQuestion: onRegenerateQuestion,
                onManageKey: onManageKey,
                onCompareTurn: onCompareTurn,
                onEditAndBranchTurn: onEditAndBranchTurn
            )
            if !composerFocused.wrappedValue || selectedMainTab != .chat {
                WuMindMainTabSwitcherBarView(
                    selectedMainTab: $selectedMainTab,
                    subtleBorder: subtleBorder,
                    onDismissKeyboard: onDismissKeyboard
                )
            }
        }
        .background(YongAmbientCanvas())
    }
}

#if DEBUG
private struct WuMindStreamQABar: View {
    @ObservedObject var store: WuMindStore

    var body: some View {
        if AppStore.isDemo, ProcessInfo.processInfo.arguments.contains("-wumind-stream-qa") {
            Button(store.streamBenchmarkResult.isEmpty ? "开始离线流样例" : store.streamBenchmarkResult) {
                store.startStreamBenchmark(batched: ProcessInfo.processInfo.arguments.contains("-wumind-batched-baseline"))
            }
            .accessibilityIdentifier("wumind.qa.stream")
            if WuMindStore.longHistoryQA {
                WuMindHistoryStreamProgress(buffer: store.streamBuffer)
            }
        }
    }
}
#endif

private struct WuMindMainTabContentView: View {
    @ObservedObject var store: WuMindStore
    let draftState: WuMindComposerDraftState
    @ObservedObject var dictation: WuMindDictationController

    let isStandaloneFullScreen: Bool
    let elevatedSurface: Color
    let subtleBorder: Color
    let activeAccentColor: Color
    let colorScheme: ColorScheme
    let turns: [WuMindTurn]
    let lazyTranscriptTurns: ArraySlice<WuMindTurn>
    let liveTranscriptTail: WuMindTurn?
    let generating: Bool
    let generatingInCurrentConversation: Bool
    let usesBaselineStreamPresentation: Bool
    let usesNativeTranscriptGrowthAnchor: Bool
    let headerModelTitle: String
    let compactComposerModelTitle: String
    let composerPlaceholder: String
    let canManualCompact: Bool
    let baseContextTokens: Int
    let windowTokenBudget: Int
    let questionLimit: Int
    let bottomAnchor: String
    let splitArtifactPreview: Bool

    @Binding var selectedMainTab: WuMindWorkspaceView.WuMindMainTab
    @Binding var isTemporaryChat: Bool
    @Binding var temporaryElapsedSeconds: Int
    @Binding var importingAttachment: Bool
    @Binding var footageSource: WuMindFootageSource?
    @Binding var selectedChatBuild: WuMindChatBuild?
    @Binding var chatBuildPreview: WuMindLocalWork?
    @Binding var chatVideoStage: String?
    @Binding var scrollFollow: WuMindScrollFollowState
    @Binding var scrollToTurnID: UUID?
    @Binding var transcriptJumpRequest: Int
    @Binding var compactedBannerExpanded: Bool
    var composerFocused: FocusState<Bool>.Binding

    let onDismissKeyboard: () -> Void
    let onOpenTool: (WuMindWorkspaceView.ToolboxDestination) -> Void
    let onSelectChatBuild: (WuMindChatBuild?) -> Void
    let onExitTemporaryChat: () -> Void
    let onOpenProjects: () -> Void
    let onOpenSchedules: () -> Void
    let onOpenSkills: () -> Void
    let onOpenInChatConnectors: () -> Void
    let onOpenWallet: () -> Void
    let onOpenModelHub: () -> Void
    let onOpenSettings: () -> Void
    let onOpenGitHub: () -> Void
    let onOpenSharedMaterials: () -> Void
    let onOpenOutlineSheet: () -> Void
    let onOpenRecentWork: (String) -> Void
    let onCopyText: (String) -> Void
    let onExportMarkdownFile: () -> Void
    let onExportPDF: () -> Void
    let onBuildConversationMarkdown: () -> String
    let onSelectSlashCommand: (WuMindSlashCommand) -> Void
    let onSelectMention: (WuMindComposerMentionItem) -> Void
    let onManualCompact: () -> Void
    let onOpenVoiceInput: () -> Void
    let onOpenRealtimeVoice: () -> Void
    let onStopGeneration: () -> Void
    let onRequestSend: () -> Void
    let onRegenerateQuestion: (String) -> Void
    let onManageKey: (WuMindProvider) -> Void
    let onCompareTurn: (WuMindTurn) -> Void
    let onEditAndBranchTurn: (WuMindTurn) -> Void

    var body: some View {
        switch selectedMainTab {
        case .chat:
            WuMindChatStageView(
                store: store,
                draftState: draftState,
                dictation: dictation,
                isStandaloneFullScreen: isStandaloneFullScreen,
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
                compactComposerModelTitle: compactComposerModelTitle,
                composerPlaceholder: composerPlaceholder,
                canManualCompact: canManualCompact,
                baseContextTokens: baseContextTokens,
                windowTokenBudget: windowTokenBudget,
                questionLimit: questionLimit,
                bottomAnchor: bottomAnchor,
                splitArtifactPreview: splitArtifactPreview,
                isTemporaryChat: isTemporaryChat,
                temporaryElapsedSeconds: temporaryElapsedSeconds,
                importingAttachment: importingAttachment,
                footageSource: $footageSource,
                selectedChatBuild: selectedChatBuild,
                chatBuildPreview: $chatBuildPreview,
                chatVideoStage: $chatVideoStage,
                scrollFollow: $scrollFollow,
                scrollToTurnID: $scrollToTurnID,
                transcriptJumpRequest: $transcriptJumpRequest,
                compactedBannerExpanded: $compactedBannerExpanded,
                composerFocused: composerFocused,
                onDismissKeyboard: onDismissKeyboard,
                onOpenTool: onOpenTool,
                onSelectChatBuild: onSelectChatBuild,
                onExitTemporaryChat: onExitTemporaryChat,
                onOpenProjects: onOpenProjects,
                onOpenSkills: onOpenSkills,
                onOpenGitHub: onOpenGitHub,
                onOpenSharedMaterials: onOpenSharedMaterials,
                onOpenInChatConnectors: onOpenInChatConnectors,
                onOpenModelHub: onOpenModelHub,
                onOpenWallet: onOpenWallet,
                onOpenOutlineSheet: onOpenOutlineSheet,
                onOpenRecentWork: onOpenRecentWork,
                onCopyText: onCopyText,
                onExportMarkdownFile: onExportMarkdownFile,
                onExportPDF: onExportPDF,
                onBuildConversationMarkdown: onBuildConversationMarkdown,
                onSelectSlashCommand: onSelectSlashCommand,
                onSelectMention: onSelectMention,
                onManualCompact: onManualCompact,
                onOpenVoiceInput: onOpenVoiceInput,
                onOpenRealtimeVoice: onOpenRealtimeVoice,
                onStopGeneration: onStopGeneration,
                onRequestSend: onRequestSend,
                onRegenerateQuestion: onRegenerateQuestion,
                onManageKey: onManageKey,
                onCompareTurn: onCompareTurn,
                onEditAndBranchTurn: onEditAndBranchTurn
            )
        case .workbench:
            WuMindStudioHubView(
                store: store,
                elevatedSurface: elevatedSurface,
                subtleBorder: subtleBorder,
                onOpenTool: onOpenTool,
                onOpenProjects: onOpenProjects,
                onOpenSchedules: onOpenSchedules,
                onOpenSkills: onOpenSkills,
                onOpenInChatConnectors: onOpenInChatConnectors,
                onOpenWallet: onOpenWallet,
                onOpenModelHub: onOpenModelHub,
                onOpenSettings: onOpenSettings,
                onSwitchToWorks: {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        selectedMainTab = .works
                    }
                },
                onStartDeepResearch: {
                    if let skill = store.allSkills.first(where: { $0.id == "builtin.deep_research" }) {
                        store.selectSkill(skill)
                    }
                    store.webSearchEnabled = true
                    store.resetWebSearchAfterNextTurn = true
                    store.agentModeEnabled = true
                    selectedChatBuild = nil
                    selectedMainTab = .chat
                    composerFocused.wrappedValue = true
                    ToastCenter.shared.show("已开启「联网深度调研」模式", style: .success)
                },
                onOpenConversation: { convoID in
                    if isTemporaryChat {
                        onExitTemporaryChat()
                    }
                    store.activeConversationID = convoID
                    selectedChatBuild = nil
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        selectedMainTab = .chat
                    }
                }
            )
        case .works:
            WuMindAssetVaultView(onOpenTool: onOpenTool)
        case .profile:
            WuMindProfileTabView(
                store: store,
                onOpenWallet: onOpenWallet,
                onOpenModelHub: onOpenModelHub,
                onOpenProjects: onOpenProjects,
                onOpenSchedules: onOpenSchedules,
                onOpenSkills: onOpenSkills,
                onOpenSettings: onOpenSettings,
                onOpenConnectors: onOpenInChatConnectors
            )
        }
    }
}

private struct WuMindChatStageView: View {
    @ObservedObject var store: WuMindStore
    let draftState: WuMindComposerDraftState
    @ObservedObject var dictation: WuMindDictationController
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let isStandaloneFullScreen: Bool
    let elevatedSurface: Color
    let subtleBorder: Color
    let activeAccentColor: Color
    let colorScheme: ColorScheme
    let turns: [WuMindTurn]
    let lazyTranscriptTurns: ArraySlice<WuMindTurn>
    let liveTranscriptTail: WuMindTurn?
    let generating: Bool
    let generatingInCurrentConversation: Bool
    let usesBaselineStreamPresentation: Bool
    let usesNativeTranscriptGrowthAnchor: Bool
    let headerModelTitle: String
    let compactComposerModelTitle: String
    let composerPlaceholder: String
    let canManualCompact: Bool
    let baseContextTokens: Int
    let windowTokenBudget: Int
    let questionLimit: Int
    let bottomAnchor: String
    let splitArtifactPreview: Bool
    let isTemporaryChat: Bool
    let temporaryElapsedSeconds: Int
    let importingAttachment: Bool

    @Binding var footageSource: WuMindFootageSource?
    let selectedChatBuild: WuMindChatBuild?
    @Binding var chatBuildPreview: WuMindLocalWork?
    @Binding var chatVideoStage: String?
    @Binding var scrollFollow: WuMindScrollFollowState
    @Binding var scrollToTurnID: UUID?
    @Binding var transcriptJumpRequest: Int
    @Binding var compactedBannerExpanded: Bool
    var composerFocused: FocusState<Bool>.Binding

    let onDismissKeyboard: () -> Void
    let onOpenTool: (WuMindWorkspaceView.ToolboxDestination) -> Void
    let onSelectChatBuild: (WuMindChatBuild?) -> Void
    let onExitTemporaryChat: () -> Void
    let onOpenProjects: () -> Void
    let onOpenSkills: () -> Void
    let onOpenGitHub: () -> Void
    let onOpenSharedMaterials: () -> Void
    let onOpenInChatConnectors: () -> Void
    let onOpenModelHub: () -> Void
    let onOpenWallet: () -> Void
    let onOpenOutlineSheet: () -> Void
    let onOpenRecentWork: (String) -> Void
    let onCopyText: (String) -> Void
    let onExportMarkdownFile: () -> Void
    let onExportPDF: () -> Void
    let onBuildConversationMarkdown: () -> String
    let onSelectSlashCommand: (WuMindSlashCommand) -> Void
    let onSelectMention: (WuMindComposerMentionItem) -> Void
    let onManualCompact: () -> Void
    let onOpenVoiceInput: () -> Void
    let onOpenRealtimeVoice: () -> Void
    let onStopGeneration: () -> Void
    let onRequestSend: () -> Void
    let onRegenerateQuestion: (String) -> Void
    let onManageKey: (WuMindProvider) -> Void
    let onCompareTurn: (WuMindTurn) -> Void
    let onEditAndBranchTurn: (WuMindTurn) -> Void

    var body: some View {
        let showInlineSplitPreview = horizontalSizeClass == .regular
            && !AppStore.isDemo
            && splitArtifactPreview
            && chatBuildPreview != nil

        HStack(spacing: 0) {
            WuMindChatColumnView(
                store: store,
                draftState: draftState,
                dictation: dictation,
                isStandaloneFullScreen: isStandaloneFullScreen,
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
                compactComposerModelTitle: compactComposerModelTitle,
                composerPlaceholder: composerPlaceholder,
                canManualCompact: canManualCompact,
                baseContextTokens: baseContextTokens,
                windowTokenBudget: windowTokenBudget,
                questionLimit: questionLimit,
                bottomAnchor: bottomAnchor,
                isTemporaryChat: isTemporaryChat,
                temporaryElapsedSeconds: temporaryElapsedSeconds,
                importingAttachment: importingAttachment,
                footageSource: $footageSource,
                selectedChatBuild: selectedChatBuild,
                chatBuildPreview: $chatBuildPreview,
                chatVideoStage: $chatVideoStage,
                scrollFollow: $scrollFollow,
                scrollToTurnID: $scrollToTurnID,
                transcriptJumpRequest: $transcriptJumpRequest,
                compactedBannerExpanded: $compactedBannerExpanded,
                composerFocused: composerFocused,
                onDismissKeyboard: onDismissKeyboard,
                onSelectChatBuild: onSelectChatBuild,
                onExitTemporaryChat: onExitTemporaryChat,
                onOpenProjects: onOpenProjects,
                onOpenSkills: onOpenSkills,
                onOpenGitHub: onOpenGitHub,
                onOpenSharedMaterials: onOpenSharedMaterials,
                onOpenInChatConnectors: onOpenInChatConnectors,
                onOpenModelHub: onOpenModelHub,
                onOpenWallet: onOpenWallet,
                onOpenOutlineSheet: onOpenOutlineSheet,
                onOpenRecentWork: onOpenRecentWork,
                onCopyText: onCopyText,
                onExportMarkdownFile: onExportMarkdownFile,
                onExportPDF: onExportPDF,
                onBuildConversationMarkdown: onBuildConversationMarkdown,
                onSelectSlashCommand: onSelectSlashCommand,
                onSelectMention: onSelectMention,
                onManualCompact: onManualCompact,
                onOpenVoiceInput: onOpenVoiceInput,
                onOpenRealtimeVoice: onOpenRealtimeVoice,
                onStopGeneration: onStopGeneration,
                onRequestSend: onRequestSend,
                onRegenerateQuestion: onRegenerateQuestion,
                onManageKey: onManageKey,
                onCompareTurn: onCompareTurn,
                onEditAndBranchTurn: onEditAndBranchTurn
            )
            .frame(maxWidth: .infinity)

            if showInlineSplitPreview, let previewWork = chatBuildPreview {
                Divider()
                WuMindChatArtifactPreview(
                    work: previewWork,
                    onReopenPPT: { deck, id in
                        WuMindPPTWorkflowStore.shared.loadExternalDeck(deck, workID: id)
                        chatBuildPreview = nil
                        onOpenTool(.ppt)
                    },
                    onReopenScene3D: { json, id in
                        WuMindSpatial3DStore.shared.openProjectJSON(json, linkedWorkID: id)
                        chatBuildPreview = nil
                        onOpenTool(.spatial3d)
                    },
                    onDismissPane: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            chatBuildPreview = nil
                        }
                    }
                )
                .id(previewWork.id)
                .frame(minWidth: 360, idealWidth: 440, maxWidth: 520)
                .transition(.move(edge: .trailing).combined(with: .opacity))
                .accessibilityIdentifier("wumind.ipad.splitPreview")
            }
        }
    }
}

private struct WuMindChatColumnView: View {
    @ObservedObject var store: WuMindStore
    let draftState: WuMindComposerDraftState
    @ObservedObject var dictation: WuMindDictationController

    let isStandaloneFullScreen: Bool
    let elevatedSurface: Color
    let subtleBorder: Color
    let activeAccentColor: Color
    let colorScheme: ColorScheme
    let turns: [WuMindTurn]
    let lazyTranscriptTurns: ArraySlice<WuMindTurn>
    let liveTranscriptTail: WuMindTurn?
    let generating: Bool
    let generatingInCurrentConversation: Bool
    let usesBaselineStreamPresentation: Bool
    let usesNativeTranscriptGrowthAnchor: Bool
    let headerModelTitle: String
    let compactComposerModelTitle: String
    let composerPlaceholder: String
    let canManualCompact: Bool
    let baseContextTokens: Int
    let windowTokenBudget: Int
    let questionLimit: Int
    let bottomAnchor: String
    let isTemporaryChat: Bool
    let temporaryElapsedSeconds: Int
    let importingAttachment: Bool

    @Binding var footageSource: WuMindFootageSource?
    let selectedChatBuild: WuMindChatBuild?
    @Binding var chatBuildPreview: WuMindLocalWork?
    @Binding var chatVideoStage: String?
    @Binding var scrollFollow: WuMindScrollFollowState
    @Binding var scrollToTurnID: UUID?
    @Binding var transcriptJumpRequest: Int
    @Binding var compactedBannerExpanded: Bool
    var composerFocused: FocusState<Bool>.Binding

    let onDismissKeyboard: () -> Void
    let onSelectChatBuild: (WuMindChatBuild?) -> Void
    let onExitTemporaryChat: () -> Void
    let onOpenProjects: () -> Void
    let onOpenSkills: () -> Void
    let onOpenGitHub: () -> Void
    let onOpenSharedMaterials: () -> Void
    let onOpenInChatConnectors: () -> Void
    let onOpenModelHub: () -> Void
    let onOpenWallet: () -> Void
    let onOpenOutlineSheet: () -> Void
    let onOpenRecentWork: (String) -> Void
    let onCopyText: (String) -> Void
    let onExportMarkdownFile: () -> Void
    let onExportPDF: () -> Void
    let onBuildConversationMarkdown: () -> String
    let onSelectSlashCommand: (WuMindSlashCommand) -> Void
    let onSelectMention: (WuMindComposerMentionItem) -> Void
    let onManualCompact: () -> Void
    let onOpenVoiceInput: () -> Void
    let onOpenRealtimeVoice: () -> Void
    let onStopGeneration: () -> Void
    let onRequestSend: () -> Void
    let onRegenerateQuestion: (String) -> Void
    let onManageKey: (WuMindProvider) -> Void
    let onCompareTurn: (WuMindTurn) -> Void
    let onEditAndBranchTurn: (WuMindTurn) -> Void

    var body: some View {
        VStack(spacing: 0) {
            WuMindChatStatusBannersView(
                store: store,
                isTemporaryChat: isTemporaryChat,
                activeAccentColor: activeAccentColor,
                onExitTemporaryChat: onExitTemporaryChat
            )
            WuMindTranscriptView(
                store: store,
                draftState: draftState,
                isStandaloneFullScreen: isStandaloneFullScreen,
                elevatedSurface: elevatedSurface,
                subtleBorder: subtleBorder,
                turns: turns,
                lazyTranscriptTurns: lazyTranscriptTurns,
                liveTranscriptTail: liveTranscriptTail,
                generating: generating,
                generatingInCurrentConversation: generatingInCurrentConversation,
                usesBaselineStreamPresentation: usesBaselineStreamPresentation,
                usesNativeTranscriptGrowthAnchor: usesNativeTranscriptGrowthAnchor,
                isTemporaryChat: isTemporaryChat,
                temporaryElapsedSeconds: temporaryElapsedSeconds,
                bottomAnchor: bottomAnchor,
                scrollFollow: $scrollFollow,
                scrollToTurnID: $scrollToTurnID,
                transcriptJumpRequest: $transcriptJumpRequest,
                compactedBannerExpanded: $compactedBannerExpanded,
                composerFocused: composerFocused,
                onDismissKeyboard: onDismissKeyboard,
                onSelectChatBuild: onSelectChatBuild,
                onOpenOutlineSheet: onOpenOutlineSheet,
                onOpenRecentWork: onOpenRecentWork,
                onCopyText: onCopyText,
                onExportMarkdownFile: onExportMarkdownFile,
                onExportPDF: onExportPDF,
                onBuildConversationMarkdown: onBuildConversationMarkdown,
                onRegenerateQuestion: onRegenerateQuestion,
                onManageKey: onManageKey,
                onOpenWallet: onOpenWallet,
                onCompareTurn: onCompareTurn,
                onEditAndBranchTurn: onEditAndBranchTurn,
                onPreviewWork: { chatBuildPreview = $0 },
                onOpenVideoStage: { chatVideoStage = $0 }
            )
            .safeAreaInset(edge: .bottom, spacing: 0) {
                WuMindChatComposerInsetView(
                    draftState: draftState,
                    store: store,
                    dictation: dictation,
                    footageSource: $footageSource,
                    placeholder: composerPlaceholder,
                    activeAccentColor: activeAccentColor,
                    elevatedSurface: elevatedSurface,
                    subtleBorder: subtleBorder,
                    colorScheme: colorScheme,
                    generating: generating,
                    importingAttachment: importingAttachment,
                    isTemporaryChat: isTemporaryChat,
                    canManualCompact: canManualCompact,
                    baseContextTokens: baseContextTokens,
                    windowTokenBudget: windowTokenBudget,
                    questionLimit: questionLimit,
                    compactModelTitle: compactComposerModelTitle,
                    headerModelTitle: headerModelTitle,
                    composerFocused: composerFocused,
                    selectedBuild: isTemporaryChat ? nil : selectedChatBuild,
                    onSelectBuild: onSelectChatBuild,
                    onSelectSlashCommand: onSelectSlashCommand,
                    onSelectMention: onSelectMention,
                    onOpenProjects: onOpenProjects,
                    onOpenSkills: onOpenSkills,
                    onOpenGitHub: onOpenGitHub,
                    onOpenSharedMaterials: onOpenSharedMaterials,
                    onOpenConnectors: onOpenInChatConnectors,
                    onOpenModelHub: onOpenModelHub,
                    onManualCompact: onManualCompact,
                    onDismissKeyboard: onDismissKeyboard,
                    onOpenVoiceInput: onOpenVoiceInput,
                    onOpenRealtimeVoice: onOpenRealtimeVoice,
                    onStop: onStopGeneration,
                    onSend: onRequestSend
                )
            }
        }
    }
}

private struct WuMindChatComposerInsetView: View {
    let draftState: WuMindComposerDraftState
    @ObservedObject var store: WuMindStore
    @ObservedObject var dictation: WuMindDictationController
    @Binding var footageSource: WuMindFootageSource?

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
        VStack(spacing: 0) {
            if let source = footageSource {
                HStack {
                    Label(source.filename, systemImage: "film").lineLimit(1)
                    Spacer()
                    Button("移除素材") { footageSource = nil }
                }
                .font(.caption)
                .padding(.horizontal)
            }
            WuMindIsolatedComposerBar(
                draftState: draftState,
                store: store,
                dictation: dictation,
                placeholder: placeholder,
                activeAccentColor: activeAccentColor,
                elevatedSurface: elevatedSurface,
                subtleBorder: subtleBorder,
                colorScheme: colorScheme,
                generating: generating,
                importingAttachment: importingAttachment,
                isTemporaryChat: isTemporaryChat,
                canManualCompact: canManualCompact,
                baseContextTokens: baseContextTokens,
                windowTokenBudget: windowTokenBudget,
                questionLimit: questionLimit,
                compactModelTitle: compactModelTitle,
                headerModelTitle: headerModelTitle,
                composerFocused: composerFocused,
                selectedBuild: selectedBuild,
                onSelectBuild: onSelectBuild,
                onSelectSlashCommand: onSelectSlashCommand,
                onSelectMention: onSelectMention,
                onOpenProjects: onOpenProjects,
                onOpenSkills: onOpenSkills,
                onOpenGitHub: onOpenGitHub,
                onOpenSharedMaterials: onOpenSharedMaterials,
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
    }
}

// MARK: - Banners & Header / Tab Chrome

private struct WuMindUpstreamNoticeBannerView: View {
    @ObservedObject var store: WuMindStore

    var body: some View {
        if let upstreamNotice = store.lastUpstreamBalanceNotice {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
                Text(upstreamNotice)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("知道了") {
                    store.lastUpstreamBalanceNotice = nil
                }
                .font(.caption2.weight(.bold))
                .foregroundStyle(.red)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.red.opacity(0.11))
            .accessibilityIdentifier("wumind.upstreamBalanceNotice")
        }
    }
}

private struct WuMindChatStatusBannersView: View {
    @ObservedObject var store: WuMindStore
    let isTemporaryChat: Bool
    let activeAccentColor: Color
    let onExitTemporaryChat: () -> Void

    var body: some View {
        if let prompt = store.searchContinuationPrompt,
           !isTemporaryChat,
           store.activeGenerationConversationID == store.activeConversationID {
            WuMindSearchContinuationBannerView(store: store, prompt: prompt)
        }
        if let bgID = store.activeGenerationConversationID,
           bgID != store.activeConversationID {
            WuMindBackgroundGenerationBannerView(
                title: store.activeGenerationConversationTitle ?? "对话",
                activeAccentColor: activeAccentColor
            ) {
                Haptics.tap()
                store.openConversation(bgID)
            }
        }
        if isTemporaryChat {
            WuMindTemporaryChatBannerView(onExit: onExitTemporaryChat)
        }
    }
}

private struct WuMindSearchContinuationBannerView: View {
    @ObservedObject var store: WuMindStore
    let prompt: WuMindStore.SearchContinuationPrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("联网搜索未完成", systemImage: "wifi.exclamationmark")
                .font(.subheadline.weight(.semibold))
            Text(prompt.message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if prompt.gatewayAction != nil {
                Button("改用网关搜索") {
                    store.resolveSearchContinuation(turnID: prompt.turnID, choice: .tryGateway)
                }
                .accessibilityIdentifier("wumind.webSearch.tryGateway")
            }
            HStack {
                Button("不联网继续") {
                    store.resolveSearchContinuation(turnID: prompt.turnID, choice: .continueOffline)
                }
                .accessibilityIdentifier("wumind.webSearch.continueOffline")
                Button("停止", role: .cancel) {
                    store.resolveSearchContinuation(turnID: prompt.turnID, choice: .cancel)
                }
                .accessibilityIdentifier("wumind.webSearch.cancel")
            }
        }
        .buttonStyle(.bordered)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.10))
        .accessibilityIdentifier("wumind.webSearch.continuation")
    }
}

private struct WuMindBackgroundGenerationBannerView: View {
    let title: String
    let activeAccentColor: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("「\(title)」正在后台生成中")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text("点击查看")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(activeAccentColor)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(activeAccentColor.opacity(0.10))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("wumind.bg.banner")
    }
}

private struct WuMindTemporaryChatBannerView: View {
    let onExit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "eye.slash.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(.orange)
            Text("临时聊天模式 · 不保存历史记录，不读写长期记忆")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer()
            Button("退出") {
                Haptics.tap()
                onExit()
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(.orange)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.11))
        .overlay(
            Rectangle()
                .frame(height: 0.7)
                .foregroundStyle(Color.orange.opacity(0.28)),
            alignment: .bottom
        )
        .accessibilityIdentifier("wumind.tempChat.banner")
    }
}

private struct WuMindTopBarView: View {
    @ObservedObject var store: WuMindStore
    let canvasBackground: Color
    let elevatedSurface: Color
    let subtleBorder: Color
    let headerModelTitle: String
    let compactHeaderModelName: String
    let generating: Bool
    let isTemporaryChat: Bool
    let hasTurns: Bool
    let selectedMainTab: WuMindWorkspaceView.WuMindMainTab

    let onReturnHome: (() -> Void)?
    let onToggleDrawer: () -> Void
    let onOpenModelHub: () -> Void
    let onToggleTemporaryChat: () -> Void
    let onNewChat: () -> Void
    let onBackToWuMindHome: () -> Void
    let onClose: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 0) {
                if let onReturnHome {
                    Button(action: onReturnHome) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回总工作区")
                    .accessibilityIdentifier("wumind.backToHome")
                }

                Button(action: onToggleDrawer) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("历史对话")
                .accessibilityIdentifier("wumind.sidebar.open")
            }

            Spacer(minLength: 8)

            Button(action: onOpenModelHub) {
                WuMindHeaderModelPickerLabel(
                    store: store,
                    compactModelName: compactHeaderModelName,
                    showBrandPrefix: false,
                    showModel: true
                )
                .frame(minHeight: 40)
                .contentShape(Capsule())
                .background(WuMindStudioTheme.cinemaSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(generating)
            .accessibilityLabel("切换模型，当前 \(headerModelTitle)")
            .accessibilityIdentifier("wumind.model.picker")

            Spacer(minLength: 8)

            Menu {
                Button(action: onNewChat) {
                    Label("新建对话", systemImage: "square.and.pencil")
                }
                Button(action: onToggleTemporaryChat) {
                    Label(isTemporaryChat ? "退出临时聊天" : "开启临时聊天", systemImage: isTemporaryChat ? "eye" : "eye.slash")
                }
                if let onClose {
                    Divider()
                    Button(action: onClose) {
                        Label("返回上一页", systemImage: "xmark")
                    }
                }
            } label: {
                Image(systemName: isTemporaryChat ? "eye.slash.fill" : "square.and.pencil")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(isTemporaryChat ? WuMindStudioTheme.flagshipAmber : WuMindStudioTheme.cinemaTextPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            } primaryAction: {
                onNewChat()
            }
            .accessibilityLabel("新建对话")
            .accessibilityIdentifier("wumind.chat.new")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(WuMindStudioTheme.cinemaBG)
    }
}

private struct WuMindHeaderModelPickerLabel: View {
    @ObservedObject var store: WuMindStore
    let compactModelName: String
    var showBrandPrefix: Bool = false
    let showModel: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(compactModelName.isEmpty ? "Yong" : compactModelName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
        }
        .padding(.horizontal, 14)
    }
}

private struct WuMindMainTabSwitcherBarView: View {
    @Binding var selectedMainTab: WuMindWorkspaceView.WuMindMainTab
    let subtleBorder: Color
    let onDismissKeyboard: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(WuMindWorkspaceView.WuMindMainTab.allCases) { tab in
                let active = selectedMainTab == tab
                Button {
                    onDismissKeyboard()
                    Haptics.select()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selectedMainTab = tab
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 18, weight: active ? .semibold : .regular))
                        Text(tab.rawValue)
                            .font(.caption2.weight(active ? .semibold : .regular))
                    }
                    .foregroundStyle(active ? WuMindStudioTheme.accent : WuMindStudioTheme.cinemaTextSecondary)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier(tab.accessibilityID)
            }
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
        .background(WuMindStudioTheme.cinemaSurface.opacity(0.82))
        .background(alignment: .top) {
            Rectangle().fill(WuMindStudioTheme.cinemaBorder).frame(height: 0.5)
        }
    }
}

// MARK: - Transcript & Welcome Canvas

private struct WuMindTranscriptView: View {
    @ObservedObject var store: WuMindStore
    let draftState: WuMindComposerDraftState

    let isStandaloneFullScreen: Bool
    let elevatedSurface: Color
    let subtleBorder: Color
    let turns: [WuMindTurn]
    let lazyTranscriptTurns: ArraySlice<WuMindTurn>
    let liveTranscriptTail: WuMindTurn?
    let generating: Bool
    let generatingInCurrentConversation: Bool
    let usesBaselineStreamPresentation: Bool
    let usesNativeTranscriptGrowthAnchor: Bool
    let isTemporaryChat: Bool
    let temporaryElapsedSeconds: Int
    let bottomAnchor: String

    @Binding var scrollFollow: WuMindScrollFollowState
    @Binding var scrollToTurnID: UUID?
    @Binding var transcriptJumpRequest: Int
    @Binding var compactedBannerExpanded: Bool
    var composerFocused: FocusState<Bool>.Binding

    let onDismissKeyboard: () -> Void
    let onSelectChatBuild: (WuMindChatBuild?) -> Void
    let onOpenOutlineSheet: () -> Void
    let onOpenRecentWork: (String) -> Void
    let onCopyText: (String) -> Void
    let onExportMarkdownFile: () -> Void
    let onExportPDF: () -> Void
    let onBuildConversationMarkdown: () -> String
    let onRegenerateQuestion: (String) -> Void
    let onManageKey: (WuMindProvider) -> Void
    let onOpenWallet: () -> Void
    let onCompareTurn: (WuMindTurn) -> Void
    let onEditAndBranchTurn: (WuMindTurn) -> Void
    let onPreviewWork: (WuMindLocalWork) -> Void
    let onOpenVideoStage: (String) -> Void

    @State private var detachedAtCount: Int?
    @State private var firstRenderedTurn: Int?
    @Environment(\.scenePhase) private var readingPhase

    private var readingScope: WuMindReadingScope? {
        guard !isTemporaryChat, let id = store.activeConversationID, !turns.isEmpty,
              store.currentStorageOwnerID == store.activeStorageOwnerID else { return nil }
        return WuMindReadingScope(owner: store.activeStorageOwnerID, conversation: id)
    }

    private func restoreReading(_ scope: WuMindReadingScope?, using scroller: ScrollViewProxy) {
        detachedAtCount = nil
        firstRenderedTurn = WuMindTranscriptWindow.initial(count: lazyTranscriptTurns.count)
        guard let scope, let turn = WuMindReadingHistory.shared.anchor(owner: scope.owner, conversation: scope.conversation),
              let target = turns.firstIndex(where: { $0.id == turn }) else {
            scrollFollow.jumpToLatest()
            return
        }
        detachedAtCount = turns.count
        scrollFollow.pauseFollow()
        firstRenderedTurn = WuMindTranscriptWindow.start(count: lazyTranscriptTurns.count,
                                                          retainedStart: nil, target: target)
        Task { @MainActor in
            await Task.yield()
            guard readingScope == scope, scrollFollow.userDetached else { return }
            scroller.scrollTo(turn, anchor: .top)
        }
    }

    var body: some View {
        GeometryReader { viewportGeo in
            ScrollViewReader { scroller in
                ZStack(alignment: .bottomTrailing) {
                    let scope = readingScope
                    WuMindTranscriptScrollArea(
                        readingScope: scope,
                        firstRenderedTurn: $firstRenderedTurn,
                        store: store,
                        draftState: draftState,
                        isStandaloneFullScreen: isStandaloneFullScreen,
                        elevatedSurface: elevatedSurface,
                        subtleBorder: subtleBorder,
                        turns: turns,
                        lazyTranscriptTurns: lazyTranscriptTurns,
                        liveTranscriptTail: liveTranscriptTail,
                        generating: generating,
                        generatingInCurrentConversation: generatingInCurrentConversation,
                        usesBaselineStreamPresentation: usesBaselineStreamPresentation,
                        usesNativeTranscriptGrowthAnchor: usesNativeTranscriptGrowthAnchor,
                        isTemporaryChat: isTemporaryChat,
                        temporaryElapsedSeconds: temporaryElapsedSeconds,
                        bottomAnchor: bottomAnchor,
                        viewportHeight: viewportGeo.size.height,
                        scroller: scroller,
                        scrollFollow: $scrollFollow,
                        scrollToTurnID: $scrollToTurnID,
                        transcriptJumpRequest: transcriptJumpRequest,
                        compactedBannerExpanded: $compactedBannerExpanded,
                        composerFocused: composerFocused,
                        onDismissKeyboard: onDismissKeyboard,
                        onSelectChatBuild: onSelectChatBuild,
                        onOpenOutlineSheet: onOpenOutlineSheet,
                        onOpenRecentWork: onOpenRecentWork,
                        onCopyText: onCopyText,
                        onExportMarkdownFile: onExportMarkdownFile,
                        onExportPDF: onExportPDF,
                        onBuildConversationMarkdown: onBuildConversationMarkdown,
                        onRegenerateQuestion: onRegenerateQuestion,
                        onManageKey: onManageKey,
                        onOpenWallet: onOpenWallet,
                        onCompareTurn: onCompareTurn,
                        onEditAndBranchTurn: onEditAndBranchTurn,
                        onPreviewWork: onPreviewWork,
                        onOpenVideoStage: onOpenVideoStage
                    )
                    .onAppear { restoreReading(scope, using: scroller) }
                    .onChange(of: scope) { newScope in restoreReading(newScope, using: scroller) }
                    .onChange(of: scrollFollow.userDetached) { detached in
                        detachedAtCount = detached ? turns.count : nil
                        if !detached { scope?.record(nil) }
                    }
                    .onDisappear { WuMindReadingHistory.shared.flush() }
                    .onChange(of: readingPhase) { phase in
                        if phase != .active { WuMindReadingHistory.shared.flush() }
                    }

                    if generatingInCurrentConversation || scrollFollow.userDetached {
                        WuMindScrollFollowToggleButton(
                            unread: max(0, turns.count - (detachedAtCount ?? turns.count)),
                            shouldAutoScroll: scrollFollow.shouldAutoScrollOnStreamTick,
                            elevatedSurface: elevatedSurface,
                            subtleBorder: subtleBorder
                        ) {
                            if scrollFollow.shouldAutoScrollOnStreamTick {
                                scrollFollow.pauseFollow()
                            } else {
                                firstRenderedTurn = WuMindTranscriptWindow.initial(count: lazyTranscriptTurns.count)
                                scrollFollow.jumpToLatest()
                                #if DEBUG
                                if WuMindStore.longHistoryQA {
                                    print("WUMIND_HISTORY jumpToLatest=true")
                                }
                                #endif
                                if usesNativeTranscriptGrowthAnchor {
                                    transcriptJumpRequest &+= 1
                                } else {
                                    var transaction = Transaction()
                                    transaction.disablesAnimations = true
                                    Task { @MainActor in
                                        await Task.yield()
                                        guard !scrollFollow.userDetached else { return }
                                        withTransaction(transaction) {
                                            scroller.scrollTo(bottomAnchor, anchor: .bottom)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct WuMindReadingScope: Equatable {
    let owner: String
    let conversation: UUID

    @MainActor func record(_ turn: UUID?) {
        let store = WuMindStore.shared
        guard owner == store.activeStorageOwnerID, owner == store.currentStorageOwnerID,
              conversation == store.activeConversationID else { return }
        WuMindReadingHistory.shared.record(turn, owner: owner, conversation: conversation)
    }
}

private struct WuMindTranscriptScrollArea: View {
    let readingScope: WuMindReadingScope?
    @Binding var firstRenderedTurn: Int?
    @ObservedObject var store: WuMindStore
    let draftState: WuMindComposerDraftState

    let isStandaloneFullScreen: Bool
    let elevatedSurface: Color
    let subtleBorder: Color
    let turns: [WuMindTurn]
    let lazyTranscriptTurns: ArraySlice<WuMindTurn>
    let liveTranscriptTail: WuMindTurn?
    let generating: Bool
    let generatingInCurrentConversation: Bool
    let usesBaselineStreamPresentation: Bool
    let usesNativeTranscriptGrowthAnchor: Bool
    let isTemporaryChat: Bool
    let temporaryElapsedSeconds: Int
    let bottomAnchor: String
    let viewportHeight: CGFloat
    let scroller: ScrollViewProxy

    @Binding var scrollFollow: WuMindScrollFollowState
    @Binding var scrollToTurnID: UUID?
    let transcriptJumpRequest: Int
    @Binding var compactedBannerExpanded: Bool
    var composerFocused: FocusState<Bool>.Binding

    let onDismissKeyboard: () -> Void
    let onSelectChatBuild: (WuMindChatBuild?) -> Void
    let onOpenOutlineSheet: () -> Void
    let onOpenRecentWork: (String) -> Void
    let onCopyText: (String) -> Void
    let onExportMarkdownFile: () -> Void
    let onExportPDF: () -> Void
    let onBuildConversationMarkdown: () -> String
    let onRegenerateQuestion: (String) -> Void
    let onManageKey: (WuMindProvider) -> Void
    let onOpenWallet: () -> Void
    let onCompareTurn: (WuMindTurn) -> Void
    let onEditAndBranchTurn: (WuMindTurn) -> Void
    let onPreviewWork: (WuMindLocalWork) -> Void
    let onOpenVideoStage: (String) -> Void

    @ViewBuilder
    private func anchorTranscriptGrowth<Content: View>(_ content: Content) -> some View {
        if #available(iOS 18, *), !usesBaselineStreamPresentation {
            content.modifier(WuMindNativeTranscriptAnchor(
                followsGrowth: generatingInCurrentConversation && scrollFollow.shouldAutoScrollOnStreamTick,
                jumpRequest: transcriptJumpRequest
            ))
        } else {
            content
        }
    }

    var body: some View {
        anchorTranscriptGrowth(
            ScrollView {
                let window = WuMindTranscriptWindow.range(count: lazyTranscriptTurns.count,
                                                           retainedStart: firstRenderedTurn,
                                                           detached: scrollFollow.userDetached)
                let start = window.lowerBound
                let more = lazyTranscriptTurns.count - window.upperBound
                if start > 0 {
                    Button {
                        let previous = lazyTranscriptTurns[lazyTranscriptTurns.startIndex + start].id
                        scrollFollow.pauseFollow()
                        firstRenderedTurn = max(0, start - WuMindTranscriptWindow.page)
                        Task { @MainActor in
                            await Task.yield()
                            if scrollFollow.userDetached { scroller.scrollTo(previous, anchor: .top) }
                        }
                    } label: {
                        Label("加载更早的对话（剩余 \(start) 条）", systemImage: "arrow.up.circle")
                            .font(.callout).frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("wumind.transcript.earlier")
                }
                WuMindTranscriptColumnStack(
                    readingScope: readingScope,
                    store: store,
                    draftState: draftState,
                    isStandaloneFullScreen: isStandaloneFullScreen,
                    elevatedSurface: elevatedSurface,
                    subtleBorder: subtleBorder,
                    turns: turns,
                    lazyTranscriptTurns: lazyTranscriptTurns.dropFirst(start).prefix(window.count),
                    liveTranscriptTail: more == 0 ? liveTranscriptTail : nil,
                    generating: generating,
                    generatingInCurrentConversation: generatingInCurrentConversation,
                    usesBaselineStreamPresentation: usesBaselineStreamPresentation,
                    usesNativeTranscriptGrowthAnchor: usesNativeTranscriptGrowthAnchor,
                    isTemporaryChat: isTemporaryChat,
                    temporaryElapsedSeconds: temporaryElapsedSeconds,
                    bottomAnchor: bottomAnchor,
                    viewportHeight: viewportHeight,
                    scroller: scroller,
                    scrollFollow: scrollFollow,
                    compactedBannerExpanded: $compactedBannerExpanded,
                    composerFocused: composerFocused,
                    onDismissKeyboard: onDismissKeyboard,
                    onSelectChatBuild: onSelectChatBuild,
                    onOpenOutlineSheet: onOpenOutlineSheet,
                    onOpenRecentWork: onOpenRecentWork,
                    onCopyText: onCopyText,
                    onExportMarkdownFile: onExportMarkdownFile,
                    onExportPDF: onExportPDF,
                    onBuildConversationMarkdown: onBuildConversationMarkdown,
                    onRegenerateQuestion: onRegenerateQuestion,
                    onManageKey: onManageKey,
                    onOpenWallet: onOpenWallet,
                    onCompareTurn: onCompareTurn,
                    onEditAndBranchTurn: onEditAndBranchTurn,
                    onPreviewWork: onPreviewWork,
                    onOpenVideoStage: onOpenVideoStage
                )
                if more > 0 {
                    Button {
                        let previous = lazyTranscriptTurns[lazyTranscriptTurns.startIndex + window.upperBound - 1].id
                        let scope = readingScope
                        firstRenderedTurn = start + WuMindTranscriptWindow.page
                        Task { @MainActor in
                            await Task.yield()
                            guard scrollFollow.userDetached, scope == readingScope else { return }
                            scroller.scrollTo(previous, anchor: .bottom)
                        }
                    } label: {
                        Label("加载后续对话（剩余 \(more) 条）", systemImage: "arrow.down.circle")
                            .font(.callout).frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("wumind.transcript.later")
                }
            }
        )
        .coordinateSpace(name: WuMindScrollFollower.viewport)
        .accessibilityIdentifier("wumind.transcript.scroll")
        .scrollDismissesKeyboard(.immediately)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded {
            if composerFocused.wrappedValue {
                onDismissKeyboard()
            }
        })
        .simultaneousGesture(
            DragGesture(minimumDistance: 8).onChanged { value in
                let dy = value.translation.height
                guard dy > abs(value.translation.width) else { return }
                var next = scrollFollow
                if !scrollFollow.userDetached {
                    firstRenderedTurn = WuMindTranscriptWindow.initial(count: lazyTranscriptTurns.count)
                }
                if readingScope != nil && turns.count > 1 && dy > 8 {
                    next.pauseFollow()
                } else {
                    next.handleUserDrag(translationY: Double(dy), isGenerating: generatingInCurrentConversation)
                }
                if next != scrollFollow { scrollFollow = next }
            }
        )
        .onChange(of: turns.last?.id) { _ in
            if scrollFollow.shouldAutoScrollOnStreamTick {
                scroller.scrollTo(bottomAnchor, anchor: .bottom)
            }
        }
        .onChange(of: scrollToTurnID) { targetID in
            guard let targetID else { return }
            if targetID != turns.last?.id {
                scrollFollow.pauseFollow()
                readingScope?.record(targetID)
            } else {
                scrollFollow.jumpToLatest()
            }
            let target = turns.firstIndex { $0.id == targetID }
            firstRenderedTurn = WuMindTranscriptWindow.start(count: lazyTranscriptTurns.count,
                                                               retainedStart: firstRenderedTurn, target: target)
            Task { @MainActor in
                await Task.yield()
                guard scrollToTurnID == targetID else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    scroller.scrollTo(targetID, anchor: .top)
                }
                scrollToTurnID = nil
            }
        }
    }
}

private struct WuMindTranscriptColumnStack: View {
    let readingScope: WuMindReadingScope?
    @ObservedObject var store: WuMindStore
    let draftState: WuMindComposerDraftState

    let isStandaloneFullScreen: Bool
    let elevatedSurface: Color
    let subtleBorder: Color
    let turns: [WuMindTurn]
    let lazyTranscriptTurns: ArraySlice<WuMindTurn>
    let liveTranscriptTail: WuMindTurn?
    let generating: Bool
    let generatingInCurrentConversation: Bool
    let usesBaselineStreamPresentation: Bool
    let usesNativeTranscriptGrowthAnchor: Bool
    let isTemporaryChat: Bool
    let temporaryElapsedSeconds: Int
    let bottomAnchor: String
    let viewportHeight: CGFloat
    let scroller: ScrollViewProxy
    let scrollFollow: WuMindScrollFollowState

    @Binding var compactedBannerExpanded: Bool
    var composerFocused: FocusState<Bool>.Binding

    let onDismissKeyboard: () -> Void
    let onSelectChatBuild: (WuMindChatBuild?) -> Void
    let onOpenOutlineSheet: () -> Void
    let onOpenRecentWork: (String) -> Void
    let onCopyText: (String) -> Void
    let onExportMarkdownFile: () -> Void
    let onExportPDF: () -> Void
    let onBuildConversationMarkdown: () -> String
    let onRegenerateQuestion: (String) -> Void
    let onManageKey: (WuMindProvider) -> Void
    let onOpenWallet: () -> Void
    let onCompareTurn: (WuMindTurn) -> Void
    let onEditAndBranchTurn: (WuMindTurn) -> Void
    let onPreviewWork: (WuMindLocalWork) -> Void
    let onOpenVideoStage: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            LazyVStack(alignment: .leading, spacing: 22) {
                if turns.isEmpty {
                    WuMindWelcomeCanvasView(
                        store: store,
                        draftState: draftState,
                        isStandaloneFullScreen: isStandaloneFullScreen,
                        isTemporaryChat: isTemporaryChat,
                        elevatedSurface: elevatedSurface,
                        subtleBorder: subtleBorder,
                        composerFocused: composerFocused,
                        onSelectChatBuild: onSelectChatBuild,
                        onOpenRecentWork: onOpenRecentWork
                    )
                    .frame(minHeight: max(0, viewportHeight - 44))
                } else {
                    if !isTemporaryChat && turns.count >= 3 {
                        WuMindTranscriptUtilityBarView(
                            turnCount: turns.count,
                            elevatedSurface: elevatedSurface,
                            subtleBorder: subtleBorder,
                            onOpenOutline: {
                                onDismissKeyboard()
                                Haptics.tap()
                                onOpenOutlineSheet()
                            },
                            onCopyMarkdown: { onCopyText(onBuildConversationMarkdown()) },
                            onExportMarkdownFile: onExportMarkdownFile,
                            onExportPDF: onExportPDF
                        )
                    }
                    if !isTemporaryChat,
                       let convo = store.activeConversation,
                       let summary = convo.compactedSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !summary.isEmpty {
                        WuMindCompactedMemoryCardView(
                            store: store,
                            conversationID: convo.id,
                            summary: summary,
                            compactedCount: max(1, convo.safeCompactedTurnCount),
                            elevatedSurface: elevatedSurface,
                            expanded: $compactedBannerExpanded,
                            onCopy: onCopyText
                        )
                    }
                    if !isTemporaryChat && store.compactingContext {
                        WuMindCompactingProgressBannerView()
                    }
                    ForEach(lazyTranscriptTurns) { turn in
                        WuMindTranscriptRowView(
                            store: store,
                            draftState: draftState,
                            turn: turn,
                            isLastTurn: turn.id == turns.last?.id,
                            generating: generating,
                            isTemporaryChat: isTemporaryChat,
                            temporaryElapsedSeconds: temporaryElapsedSeconds,
                            usesBaselineStreamPresentation: usesBaselineStreamPresentation,
                            elevatedSurface: elevatedSurface,
                            subtleBorder: subtleBorder,
                            composerFocused: composerFocused,
                            onCopyText: onCopyText,
                            onRegenerateQuestion: onRegenerateQuestion,
                            onManageKey: onManageKey,
                            onOpenWallet: onOpenWallet,
                            onCompareTurn: onCompareTurn,
                            onEditAndBranchTurn: onEditAndBranchTurn,
                            onPreviewWork: onPreviewWork,
                            onOpenVideoStage: onOpenVideoStage
                        )
                        .background {
                            // A boolean crossing (including row spacing), not a stream of offsets.
                            if scrollFollow.userDetached, let readingScope {
                                Color.clear.onGeometryChange(for: Bool.self) { geometry in
                                    let frame = geometry.frame(in: .named(WuMindScrollFollower.viewport))
                                    return frame.minY <= 24 && frame.maxY + 22 > 24
                                } action: { atTop in
                                    if atTop { readingScope.record(turn.id) }
                                }
                            }
                        }
                        .id(turn.id)
                    }
                }
            }
            // The reply being streamed sits outside the LazyVStack: its height
            // changes on every stream tick, and inside the lazy stack that kept
            // LazySubviewPlacements re-estimating all rows, adjusting the offset
            // and signalling prefetch in a loop that pinned the main thread on
            // iPhone (stack samples from WuMind Layout Check run 46110672767).
            if let live = liveTranscriptTail {
                WuMindTranscriptRowView(
                    store: store,
                    draftState: draftState,
                    turn: live,
                    isLastTurn: true,
                    generating: generating,
                    isTemporaryChat: isTemporaryChat,
                    temporaryElapsedSeconds: temporaryElapsedSeconds,
                    usesBaselineStreamPresentation: usesBaselineStreamPresentation,
                    elevatedSurface: elevatedSurface,
                    subtleBorder: subtleBorder,
                    composerFocused: composerFocused,
                    onCopyText: onCopyText,
                    onRegenerateQuestion: onRegenerateQuestion,
                    onManageKey: onManageKey,
                    onOpenWallet: onOpenWallet,
                    onCompareTurn: onCompareTurn,
                    onEditAndBranchTurn: onEditAndBranchTurn,
                    onPreviewWork: onPreviewWork,
                    onOpenVideoStage: onOpenVideoStage
                )
                .id(live.id)
            }
            HStack(spacing: 0) {
                #if DEBUG
                if WuMindStore.longHistoryQA {
                    Text("离线样本末尾").font(.caption)
                        .accessibilityIdentifier("wumind.qa.historyBottom")
                }
                #endif
            }
            .frame(minHeight: 8)
            .id(bottomAnchor)
        }
        .background {
            if !usesNativeTranscriptGrowthAnchor && generatingInCurrentConversation && scrollFollow.shouldAutoScrollOnStreamTick {
                WuMindScrollFollower(
                    streamBuffer: store.streamBuffer,
                    viewportHeight: viewportHeight,
                    baseline: usesBaselineStreamPresentation
                ) { needsScroll in
                    guard scrollFollow.shouldAutoScrollOnStreamTick else { return }
                    #if DEBUG
                    store.streamBenchmark?.recordFollowCheck(requestedScroll: needsScroll)
                    #endif
                    guard needsScroll else { return }
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { scroller.scrollTo(bottomAnchor, anchor: .bottom) }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
    }
}

private struct WuMindScrollFollowToggleButton: View {
    let unread: Int
    let shouldAutoScroll: Bool
    let elevatedSurface: Color
    let subtleBorder: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(
                shouldAutoScroll ? "暂停滚动" : (unread > 0 ? "\(unread) 条新消息 · 回到最新" : "回到最新"),
                systemImage: shouldAutoScroll ? "pause.fill" : "arrow.down"
            )
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(elevatedSurface, in: Capsule())
            .overlay(Capsule().strokeBorder(subtleBorder, lineWidth: 1))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("wumind.scroll.followToggle")
        .padding(.trailing, 16)
        .padding(.bottom, 10)
    }
}

private struct WuMindCompactingProgressBannerView: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("正在自动压缩早期上下文（保留最近对话 verbatim）…")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.indigo.opacity(0.22), lineWidth: 0.8)
        )
        .accessibilityIdentifier("wumind.context.compacting")
    }
}

private struct WuMindTranscriptRowView: View {
    @ObservedObject var store: WuMindStore
    let draftState: WuMindComposerDraftState
    let turn: WuMindTurn
    let isLastTurn: Bool
    let generating: Bool
    let isTemporaryChat: Bool
    let temporaryElapsedSeconds: Int
    let usesBaselineStreamPresentation: Bool
    let elevatedSurface: Color
    let subtleBorder: Color
    var composerFocused: FocusState<Bool>.Binding

    let onCopyText: (String) -> Void
    let onRegenerateQuestion: (String) -> Void
    let onManageKey: (WuMindProvider) -> Void
    let onOpenWallet: () -> Void
    let onCompareTurn: (WuMindTurn) -> Void
    let onEditAndBranchTurn: (WuMindTurn) -> Void
    let onPreviewWork: (WuMindLocalWork) -> Void
    let onOpenVideoStage: (String) -> Void

    var body: some View {
        Group {
            if store.activeTurnID == turn.id {
                WuMindStreamingTurnView(
                    turn: turn,
                    streamBuffer: store.streamBuffer,
                    baseline: usesBaselineStreamPresentation,
                    streamSmoothMode: store.preferences.streamSmoothMode,
                    thinkingStartedAt: store.thinkingStartedAt,
                    elevatedSurface: elevatedSurface,
                    subtleBorder: subtleBorder,
                    onCopy: onCopyText,
                    onRetryPrompt: { prompt in
                        draftState.setText(prompt)
                        composerFocused.wrappedValue = true
                    },
                    onRegenerate: {
                        onRegenerateQuestion(turn.question)
                    },
                    onManageKey: {
                        onManageKey(turn.provider)
                    },
                    onOpenWallet: onOpenWallet
                )
            } else {
                let canRecover = !isTemporaryChat && (turn.clientRequestID?.isEmpty == false)
                WuMindTurnView(
                    turn: turn,
                    isLast: isLastTurn,
                    isGenerating: turn.state == .generating,
                    liveElapsedSeconds: isTemporaryChat ? temporaryElapsedSeconds : 1,
                    thinkingStartedAt: nil,
                    elevatedSurface: elevatedSurface,
                    subtleBorder: subtleBorder,
                    onCopy: onCopyText,
                    onRetryPrompt: { prompt in
                        draftState.setText(prompt)
                        composerFocused.wrappedValue = true
                    },
                    onRegenerate: {
                        onRegenerateQuestion(turn.question)
                    },
                    onManageKey: {
                        onManageKey(turn.provider)
                    },
                    onOpenWallet: onOpenWallet,
                    onCompare: isTemporaryChat ? nil : {
                        onCompareTurn(turn)
                    },
                    onAdoptComparison: { compID in
                        if let cid = store.activeConversationID {
                            store.adoptComparison(conversationID: cid, turnID: turn.id, comparisonID: compID)
                            Haptics.success()
                            ToastCenter.shared.show("已标记采纳该复核版本", style: .success)
                        }
                    },
                    onRecoverTask: canRecover ? {
                        guard let cid = store.activeConversationID else { return }
                        Task { @MainActor in
                            let msg = await store.recoverInterruptedTurn(conversationID: cid, turnID: turn.id)
                            ToastCenter.shared.show(msg, style: msg.contains("恢复") ? .success : .info)
                        }
                    } : nil,
                    onQuoteFollowUp: { answerText in
                        let snippet = WuMindConversationExporter.quoteSnippet(from: answerText)
                        guard !snippet.isEmpty else { return }
                        Haptics.tap()
                        draftState.setText(snippet)
                        composerFocused.wrappedValue = true
                    },
                    onEditAndBranch: isTemporaryChat ? nil : {
                        onEditAndBranchTurn(turn)
                    },
                    onSwitchBranch: isTemporaryChat ? nil : { delta in
                        guard let cid = store.activeConversationID else { return }
                        Haptics.select()
                        store.switchTurnBranch(conversationID: cid, turnID: turn.id, delta: delta)
                    }
                )
                .equatable()
            }
            if let workID = turn.chatBuildWorkID {
                WuMindInlineBuildCard(
                    workID: workID,
                    onPreview: onPreviewWork,
                    onVideoStage: { onOpenVideoStage(workID) }
                )
            }
        }
    }
}

private struct WuMindTranscriptUtilityBarView: View {
    let turnCount: Int
    let elevatedSurface: Color
    let subtleBorder: Color
    let onOpenOutline: () -> Void
    let onCopyMarkdown: () -> Void
    let onExportMarkdownFile: () -> Void
    let onExportPDF: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if turnCount >= 2 {
                Button(action: onOpenOutline) {
                    Label("目录 · \(turnCount) 轮", systemImage: "list.bullet.indent")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(elevatedSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(subtleBorder, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("wumind.chat.outline")
            }

            Menu {
                Button(action: onCopyMarkdown) {
                    Label("复制为 Markdown", systemImage: "doc.on.doc")
                }
                Button(action: onExportMarkdownFile) {
                    Label("导出 Markdown 文件 (.md)", systemImage: "doc.plaintext")
                }
                Button(action: onExportPDF) {
                    Label("导出 PDF 文档 (.pdf)", systemImage: "doc.richtext")
                }
            } label: {
                Label("导出", systemImage: "square.and.arrow.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(elevatedSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(subtleBorder, lineWidth: 0.8))
            }
            .accessibilityIdentifier("wumind.chat.export")

            Spacer(minLength: 0)
        }
    }
}

private struct WuMindCompactedMemoryCardView: View {
    @ObservedObject var store: WuMindStore
    let conversationID: UUID
    let summary: String
    let compactedCount: Int
    let elevatedSurface: Color
    @Binding var expanded: Bool
    let onCopy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Haptics.tap()
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.indigo)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("已自动压缩前 \(compactedCount) 轮历史上下文")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("Claude 模式连续记忆 · 窗口上限 \(store.maxContextLabel) Tokens")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            if expanded {
                Divider()
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Button {
                        onCopy(summary)
                    } label: {
                        Label("复制压缩记忆", systemImage: "doc.on.doc")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.indigo)
                    Spacer()
                    Button {
                        Haptics.tap()
                        store.clearCompaction(conversationID: conversationID)
                        expanded = false
                    } label: {
                        Label("恢复原始上下文", systemImage: "arrow.uturn.backward")
                            .font(.caption2.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.indigo.opacity(0.26), lineWidth: 1)
        )
        .accessibilityIdentifier("wumind.context.compactedCard")
    }
}

private struct WuMindWelcomeCanvasView: View {
    @ObservedObject var store: WuMindStore
    let draftState: WuMindComposerDraftState
    let isStandaloneFullScreen: Bool
    let isTemporaryChat: Bool
    let elevatedSurface: Color
    let subtleBorder: Color
    var composerFocused: FocusState<Bool>.Binding
    let onSelectChatBuild: (WuMindChatBuild?) -> Void
    let onOpenRecentWork: (String) -> Void

    @State private var recentWork: WuMindLocalWork? = nil

    private var greetingLine: String {
        if isTemporaryChat { return "临时对话，离开后不会保存记录" }
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "早上好，有什么我可以帮你？"
        case 12..<18: return "下午好，有什么我可以帮你？"
        case 18..<23: return "晚上好，有什么我可以帮你？"
        default: return "夜深了，有什么我可以帮你？"
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 48)

            Text("Yong")
                .font(.system(size: 34, weight: .semibold, design: .default))
                .tracking(-0.4)
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)

            Text(greetingLine)
                .font(.body)
                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("wumind.chat.greeting")

            if !isTemporaryChat, let recentWork {
                Button {
                    Haptics.tap()
                    onOpenRecentWork(recentWork.id)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: recentWork.workType.iconName)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(WuMindStudioTheme.accent)
                        Text("继续：\(recentWork.title.isEmpty ? recentWork.workType.title : recentWork.title)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .background(WuMindStudioTheme.cinemaSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .padding(.top, 12)
                .accessibilityIdentifier("wumind.starter.recentWork")
            }

            Spacer(minLength: 48)
        }
        .padding(.horizontal, WuMindStudioTheme.Layout.pageHorizontal)
        .frame(maxWidth: DS.readableWidth, alignment: .center)
        .frame(maxWidth: .infinity)
        .task(id: store.currentStorageOwnerID) {
            guard !AppStore.isDemo else {
                recentWork = nil
                return
            }
            recentWork = WuMindWorksStore.shared.works.first
        }
    }
}

private struct WuMindWelcomeScenarioCard: View {
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let id: String
    let elevatedSurface: Color
    let subtleBorder: Color
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 26, height: 26)
                        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
            .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(subtleBorder, lineWidth: 0.9)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)，\(subtitle)")
        .accessibilityIdentifier(id)
    }
}

// MARK: - History Sidebar Drawer

private struct WuMindHistoryDrawerView: View {
    @ObservedObject var store: WuMindStore
    let draftState: WuMindComposerDraftState
    let filteredConversations: [WuMindConversation]
    let elevatedSurface: Color
    let subtleBorder: Color
    let activeAccentColor: Color
    let isStandaloneFullScreen: Bool

    @Binding var drawerOpen: Bool
    @Binding var drawerSearch: String
    @Binding var includeArchivedInSearch: Bool
    @Binding var selectedMainTab: WuMindWorkspaceView.WuMindMainTab

    let onClose: (() -> Void)?
    let onHideDutyMode: (() -> Void)?
    let onRestoreDutyMode: (() -> Void)?
    let onDismissKeyboard: () -> Void
    let onOpenArchivedSheet: () -> Void
    let onConfirmClearAll: () -> Void
    let onOpenProjects: () -> Void
    let onOpenSkills: () -> Void
    let onOpenSchedules: () -> Void
    let onOpenWallet: () -> Void
    let onOpenSync: () -> Void
    let onOpenSettings: () -> Void
    let onOpenModelHub: () -> Void
    let onArchiveConversation: (WuMindConversation) -> Void
    let onRenameConversation: (WuMindConversation) -> Void

    var body: some View {
        GeometryReader { geo in
            let drawerWidth = min(316, geo.size.width * 0.84)
            VStack(spacing: 0) {
                WuMindHistoryDrawerHeaderView(
                    archivedCount: store.archivedConversations.count,
                    hasConversations: !store.conversations.isEmpty,
                    includeArchivedInSearch: $includeArchivedInSearch,
                    onOpenArchived: onOpenArchivedSheet,
                    onConfirmClearAll: onConfirmClearAll,
                    onNewChat: {
                        Haptics.tap()
                        store.startNewConversation()
                        draftState.clear()
                        selectedMainTab = .chat
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                            drawerOpen = false
                        }
                    }
                )

                WuMindHistoryDrawerSearchView(
                    drawerSearch: $drawerSearch,
                    includeArchivedInSearch: $includeArchivedInSearch,
                    archivedCount: store.archivedConversations.count,
                    onOpenArchived: onOpenArchivedSheet
                )

                Divider()

                WuMindHistoryConversationListView(
                    store: store,
                    filteredConversations: filteredConversations,
                    drawerSearch: drawerSearch,
                    includeArchivedInSearch: $includeArchivedInSearch,
                    activeAccentColor: activeAccentColor,
                    onSelectConversation: { convoID in
                        onDismissKeyboard()
                        Haptics.tap()
                        store.openConversation(convoID)
                        selectedMainTab = .chat
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                            drawerOpen = false
                        }
                    },
                    onArchiveConversation: onArchiveConversation,
                    onRenameConversation: onRenameConversation
                )

                Divider()

                WuMindHistoryDrawerFooterView(
                    store: store,
                    isStandaloneFullScreen: isStandaloneFullScreen,
                    onClose: onClose,
                    onHideDutyMode: onHideDutyMode,
                    onRestoreDutyMode: onRestoreDutyMode,
                    onDismissKeyboard: onDismissKeyboard,
                    onCloseDrawer: { drawerOpen = false },
                    onOpenProjects: onOpenProjects,
                    onOpenSkills: onOpenSkills,
                    onOpenSchedules: onOpenSchedules,
                    onOpenWallet: onOpenWallet,
                    onOpenSync: onOpenSync,
                    onOpenSettings: onOpenSettings,
                    onOpenModelHub: onOpenModelHub
                )
            }
            .frame(width: drawerWidth, alignment: .leading)
            .frame(maxHeight: .infinity)
            .background(elevatedSurface.ignoresSafeArea())
            .overlay(alignment: .trailing) {
                Rectangle().fill(subtleBorder).frame(width: 1).ignoresSafeArea()
            }
            .shadow(color: Color.black.opacity(0.25), radius: 22, x: 6, y: 0)
        }
    }
}

private struct WuMindHistoryDrawerHeaderView: View {
    let archivedCount: Int
    let hasConversations: Bool
    @Binding var includeArchivedInSearch: Bool
    let onOpenArchived: () -> Void
    let onConfirmClearAll: () -> Void
    let onNewChat: () -> Void

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            Text("对话历史")
                .font(DS.Font.headline)
            Spacer()
            Menu {
                Button {
                    Haptics.tap()
                    onOpenArchived()
                } label: {
                    Label("已归档（\(archivedCount)）", systemImage: "archivebox")
                }
                .accessibilityIdentifier("wumind.history.archivedEntry")

                Toggle(isOn: $includeArchivedInSearch) {
                    Label("搜索时包含已归档", systemImage: "magnifyingglass")
                }

                if hasConversations {
                    Divider()
                    Button(role: .destructive, action: onConfirmClearAll) {
                        Label("清空全部历史", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("历史更多操作")
            .accessibilityIdentifier("wumind.history.moreMenu")

            Button(action: onNewChat) {
                Label("新对话", systemImage: "square.and.pencil")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(DS.Palette.accent.opacity(0.15), in: Capsule())
                    .foregroundStyle(DS.Palette.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }
}

private struct WuMindHistoryDrawerSearchView: View {
    @Binding var drawerSearch: String
    @Binding var includeArchivedInSearch: Bool
    let archivedCount: Int
    let onOpenArchived: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("搜索历史对话", text: $drawerSearch)
                    .font(.subheadline)
                    .accessibilityIdentifier("wumind.history.search")
                if !drawerSearch.isEmpty {
                    Button { drawerSearch = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            if !drawerSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || archivedCount > 0 {
                HStack(spacing: 8) {
                    Button {
                        Haptics.select()
                        includeArchivedInSearch.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: includeArchivedInSearch ? "checkmark.circle.fill" : "circle")
                                .font(.caption2.weight(.semibold))
                            Text("包含已归档")
                                .font(.caption2.weight(.semibold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            includeArchivedInSearch
                                ? Color.indigo.opacity(0.16)
                                : Color.secondary.opacity(0.10),
                            in: Capsule()
                        )
                        .foregroundStyle(includeArchivedInSearch ? Color.indigo : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(includeArchivedInSearch ? .isSelected : [])
                    .accessibilityIdentifier("wumind.history.includeArchived")

                    Spacer()

                    if archivedCount > 0 {
                        Button {
                            Haptics.tap()
                            onOpenArchived()
                        } label: {
                            Label("已归档 \(archivedCount)", systemImage: "archivebox")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("wumind.history.archivedQuickLink")
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }
}

private struct WuMindHistoryConversationListView: View {
    @ObservedObject var store: WuMindStore
    let filteredConversations: [WuMindConversation]
    let drawerSearch: String
    @Binding var includeArchivedInSearch: Bool
    let activeAccentColor: Color
    let onSelectConversation: (UUID) -> Void
    let onArchiveConversation: (WuMindConversation) -> Void
    let onRenameConversation: (WuMindConversation) -> Void

    var body: some View {
        if filteredConversations.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.title2)
                    .foregroundStyle(.tertiary)
                Text(drawerSearch.isEmpty ? "暂无历史对话" : "未找到匹配的对话")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if !drawerSearch.isEmpty && !includeArchivedInSearch && !store.archivedConversations.isEmpty {
                    Button("包含已归档继续搜索") {
                        includeArchivedInSearch = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.indigo)
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, 40)
        } else {
            let pinned = filteredConversations.filter { !$0.isArchived && $0.isPinned }
            let recent = filteredConversations.filter { !$0.isArchived && !$0.isPinned }
            let archivedHits = filteredConversations.filter(\.isArchived)
            List {
                if !pinned.isEmpty {
                    Section {
                        ForEach(pinned) { convo in
                            WuMindHistoryConversationRowView(
                                store: store,
                                convo: convo,
                                activeAccentColor: activeAccentColor,
                                onSelect: { onSelectConversation(convo.id) },
                                onArchive: { onArchiveConversation(convo) },
                                onRename: { onRenameConversation(convo) }
                            )
                        }
                    } header: {
                        Text("置顶对话")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
                if !recent.isEmpty {
                    Section {
                        ForEach(recent) { convo in
                            WuMindHistoryConversationRowView(
                                store: store,
                                convo: convo,
                                activeAccentColor: activeAccentColor,
                                onSelect: { onSelectConversation(convo.id) },
                                onArchive: { onArchiveConversation(convo) },
                                onRename: { onRenameConversation(convo) }
                            )
                        }
                    } header: {
                        if !pinned.isEmpty || !archivedHits.isEmpty {
                            Text("最近对话")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if !archivedHits.isEmpty {
                    Section {
                        ForEach(archivedHits) { convo in
                            WuMindHistoryConversationRowView(
                                store: store,
                                convo: convo,
                                activeAccentColor: activeAccentColor,
                                onSelect: { onSelectConversation(convo.id) },
                                onArchive: { onArchiveConversation(convo) },
                                onRename: { onRenameConversation(convo) }
                            )
                        }
                    } header: {
                        Text("已归档匹配")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.indigo)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
    }
}

private struct WuMindHistoryConversationRowView: View {
    @ObservedObject var store: WuMindStore
    let convo: WuMindConversation
    let activeAccentColor: Color
    let onSelect: () -> Void
    let onArchive: () -> Void
    let onRename: () -> Void

    var body: some View {
        let active = convo.id == store.activeConversationID
        let isStreamingHere = convo.id == store.activeGenerationConversationID && store.isGenerating
        Button(action: onSelect) {
            HStack(spacing: 10) {
                if isStreamingHere {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 24)
                } else {
                    Image(systemName: convo.isArchived ? "archivebox.fill" : (convo.isPinned ? "pin.fill" : convo.provider.iconName))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(convo.isArchived ? .indigo : (convo.isPinned ? .orange : convo.provider.brandColor))
                        .frame(width: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(convo.title)
                            .font(.subheadline.weight(active ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if convo.isArchived {
                            Text("已归档")
                                .font(.system(size: 9.5, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.indigo.opacity(0.15), in: Capsule())
                                .foregroundStyle(.indigo)
                        }
                    }
                    HStack(spacing: 6) {
                        Text(isStreamingHere ? "正在后台生成…" : convo.modelDisplayName)
                            .foregroundStyle(isStreamingHere ? activeAccentColor : .secondary)
                        Text("·")
                        Text(convo.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                active ? convo.provider.brandColor.opacity(0.14) : Color.clear,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if convo.isArchived {
                Button {
                    _ = store.unarchiveConversation(convo.id)
                    ToastCenter.shared.show("已取消归档，已恢复至原位置", style: .success)
                } label: {
                    Label("取消归档", systemImage: "tray.and.arrow.up")
                }
                .tint(.indigo)
            } else {
                Button(action: onArchive) {
                    Label("归档", systemImage: "archivebox")
                }
                .tint(.indigo)
            }
        }
        .contextMenu {
            if !convo.isArchived {
                Button {
                    store.togglePin(convo.id)
                } label: {
                    Label(convo.isPinned ? "取消置顶" : "置顶对话", systemImage: convo.isPinned ? "pin.slash" : "pin")
                }
            }
            Button(action: onRename) {
                Label("重命名", systemImage: "pencil")
            }
            if convo.isArchived {
                Button {
                    _ = store.unarchiveConversation(convo.id)
                    ToastCenter.shared.show("已取消归档，已恢复至原位置", style: .success)
                } label: {
                    Label("取消归档", systemImage: "tray.and.arrow.up")
                }
            } else {
                Button(action: onArchive) {
                    Label("归档", systemImage: "archivebox")
                }
            }
            Button(role: .destructive) {
                store.deleteConversation(convo.id)
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }
}

private struct WuMindHistoryDrawerFooterView: View {
    @ObservedObject var store: WuMindStore
    let isStandaloneFullScreen: Bool
    let onClose: (() -> Void)?
    let onHideDutyMode: (() -> Void)?
    let onRestoreDutyMode: (() -> Void)?
    let onDismissKeyboard: () -> Void
    let onCloseDrawer: () -> Void
    let onOpenProjects: () -> Void
    let onOpenSkills: () -> Void
    let onOpenSchedules: () -> Void
    let onOpenWallet: () -> Void
    let onOpenSync: () -> Void
    let onOpenSettings: () -> Void
    let onOpenModelHub: () -> Void

    var body: some View {
        VStack(spacing: 3) {
            WuMindHistoryDrawerActionRow(
                title: store.activeProject.map { "项目：\($0.name)" } ?? "项目空间（\(store.projects.count)）",
                icon: "folder.fill",
                onDismissKeyboard: onDismissKeyboard
            ) {
                onCloseDrawer()
                onOpenProjects()
            }
            WuMindHistoryDrawerActionRow(
                title: "定制中心（\(store.installedConnectorIDs.count) 插件 · Skills）",
                icon: "puzzlepiece.extension.fill",
                onDismissKeyboard: onDismissKeyboard
            ) {
                onCloseDrawer()
                onOpenSkills()
            }
            WuMindHistoryDrawerActionRow(
                title: "定时任务（\(store.scheduledTasks.filter(\.enabled).count) 运行中）",
                icon: "clock.arrow.circlepath",
                onDismissKeyboard: onDismissKeyboard
            ) {
                onCloseDrawer()
                onOpenSchedules()
            }
            WuMindHistoryDrawerActionRow(
                title: store.managedBalanceYuan.map { String(format: "Yong 钱包（¥%.2f）", $0) } ?? "Yong 钱包与用量",
                icon: "creditcard",
                onDismissKeyboard: onDismissKeyboard
            ) {
                onCloseDrawer()
                onOpenWallet()
            }
            WuMindHistoryDrawerActionRow(
                title: "跨设备加密同步（iPhone ↔ iPad）",
                icon: "icloud.and.arrow.up.fill",
                onDismissKeyboard: onDismissKeyboard
            ) {
                onCloseDrawer()
                onOpenSync()
            }
            WuMindHistoryDrawerActionRow(
                title: "Yong 设置与长期记忆",
                icon: "gearshape.fill",
                onDismissKeyboard: onDismissKeyboard
            ) {
                onCloseDrawer()
                onOpenSettings()
            }
            WuMindHistoryDrawerActionRow(
                title: "模型与 API Key 中心",
                icon: "key",
                onDismissKeyboard: onDismissKeyboard
            ) {
                onCloseDrawer()
                onOpenModelHub()
            }
            if isStandaloneFullScreen, let onRestoreDutyMode {
                Divider().padding(.vertical, 3)
                WuMindHistoryDrawerActionRow(
                    title: "恢复显示值班界面",
                    icon: "calendar.badge.clock",
                    onDismissKeyboard: onDismissKeyboard
                ) {
                    onCloseDrawer()
                    store.flushSave()
                    onRestoreDutyMode()
                }
                .accessibilityIdentifier("wumind.restoreDutyMode")
            } else if let onClose {
                Divider().padding(.vertical, 3)
                if let onHideDutyMode {
                    WuMindHistoryDrawerActionRow(
                        title: "隐藏值班界面（全屏纯享）",
                        icon: "eye.slash.circle",
                        onDismissKeyboard: onDismissKeyboard
                    ) {
                        onCloseDrawer()
                        store.flushSave()
                        onHideDutyMode()
                    }
                    .accessibilityIdentifier("wumind.hideDutyMode")
                }
                WuMindHistoryDrawerActionRow(
                    title: "返回值班 App 主页",
                    icon: "arrow.uturn.left.circle",
                    onDismissKeyboard: onDismissKeyboard
                ) {
                    onCloseDrawer()
                    store.flushSave()
                    onClose()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct WuMindHistoryDrawerActionRow: View {
    let title: String
    let icon: String
    var destructive: Bool = false
    let onDismissKeyboard: () -> Void
    let action: () -> Void

    var body: some View {
        Button {
            onDismissKeyboard()
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(destructive ? DS.Palette.danger : .secondary)
                    .frame(width: 24)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(destructive ? DS.Palette.danger : .primary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Mandatory Registration Overlay, Archive Undo Banner & Keyboard Shortcuts

private struct WuMindMandatoryRegistrationView: View {
    @ObservedObject var store: WuMindStore
    let canvasBackground: Color
    @Binding var regNameDraft: String
    let regBusy: Bool
    let regError: String?
    let onSubmit: () -> Void
    let onReturnHome: (() -> Void)?
    let onClose: (() -> Void)?

    @State private var showPairingSection = false
    @State private var pairingCodeDraft = ""
    @State private var pairingBusy = false
    @State private var pairingError: String? = nil

    private var trimmedName: String {
        regNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                HStack(spacing: DS.Space.s) {
                    if let onReturnHome {
                        Button(action: onReturnHome) {
                            Label("返回首页", systemImage: "chevron.left")
                                .font(DS.Font.callout)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("wumind.registration.backHome")
                    } else if let onClose {
                        Button(action: onClose) {
                            Label("返回上一页", systemImage: "chevron.left")
                                .font(DS.Font.callout)
                        }
                        .buttonStyle(.bordered)
                    }
                    Spacer()
                }

                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text("创建或登录 Yong 账号").font(DS.Font.title)
                    Text("用昵称保存个人作品和账单；若已在手机端注册，可直接用跨设备配对码登录。")
                        .font(DS.Font.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                TextField("姓名或常用昵称", text: $regNameDraft)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.nickname)
                    .submitLabel(.done)
                    .onSubmit {
                        if !trimmedName.isEmpty && !regBusy { onSubmit() }
                    }
                    .accessibilityIdentifier("wumind.registration.nameInput")

                if let regError {
                    AppErrorBannerCard(message: regError)
                    Button {
                        Haptics.tap()
                        let name = trimmedName.isEmpty ? (AppStore.shared.myRosterName ?? "Yong 用户") : trimmedName
                        store.registerLocalWuMindProfile(displayName: name)
                        ToastCenter.shared.show("已以本机模式进入 Yong（网络恢复后可在钱包一键连接云端）", style: .info)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "ipad.and.iphone")
                            Text("先以本机模式进入 Yong（支持自有 API）")
                                .font(DS.Font.callout)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("wumind.registration.offlineFallback")
                }

                AppPrimaryCTA(
                    title: "注册并进入 Yong",
                    isLoading: regBusy,
                    isDisabled: trimmedName.isEmpty || pairingBusy,
                    action: onSubmit
                )
                .accessibilityIdentifier("wumind.registration.submit")

                Divider().padding(.vertical, DS.Space.xxs)

                DisclosureGroup(isExpanded: $showPairingSection) {
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        Text("在已登录的 iPhone 端打开 Yong › 侧边栏 › 跨设备同步，生成配对码后输入下方即可同步账号与余额。")
                            .font(DS.Font.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        TextField("输入配对码（如 SYNC-XXXX-XXXX）", text: $pairingCodeDraft)
                            .textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled(true)
                            .accessibilityIdentifier("wumind.registration.pairingInput")
                        if let pairingError {
                            AppErrorBannerCard(message: pairingError)
                        }
                        Button {
                            claimPairingCode()
                        } label: {
                            HStack(spacing: 6) {
                                if pairingBusy {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "link.badge.plus")
                                }
                                Text(pairingBusy ? "正在验证配对码…" : "用配对码登录已有账号")
                                    .font(DS.Font.callout)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(pairingBusy || regBusy || pairingCodeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("wumind.registration.pairingSubmit")
                    }
                    .padding(.top, DS.Space.xs)
                } label: {
                    Label("已有 Yong 账号？使用跨设备配对码登录", systemImage: "qrcode.viewfinder")
                        .font(DS.Font.callout)
                        .foregroundStyle(.primary)
                }
                .accessibilityIdentifier("wumind.registration.pairingToggle")
            }
            .frame(maxWidth: 500, alignment: .leading)
            .padding(DS.Space.l)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(canvasBackground.ignoresSafeArea())
        .accessibilityIdentifier("wumind.registration.gate")
    }

    private func claimPairingCode() {
        let code = pairingCodeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return }
        pairingBusy = true
        pairingError = nil
        Task { @MainActor in
            defer { pairingBusy = false }
            do {
                _ = try await store.claimDevicePairingCode(code)
                ToastCenter.shared.show("已同步并登录已有 Yong 账号", style: .success)
                if store.channel == .managed {
                    try? await store.syncManagedGatewayConfig()
                }
            } catch WuMindGatewayClient.GatewayError.network {
                pairingError = WuMindGatewayDiagnostics.lastNetworkErrorHint
                    ?? WuMindGatewayClient.GatewayError.network.errorDescription
            } catch {
                pairingError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

struct WuMindArchiveUndoBannerView: View {
    let target: (id: UUID, title: String)?
    let onUndo: (UUID) -> Void

    var body: some View {
        if let undo = target {
            HStack(spacing: 10) {
                Image(systemName: "archivebox.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text("已归档「\(undo.title)」")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Button("撤销") {
                    Haptics.tap()
                    onUndo(undo.id)
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(Color(red: 0.56, green: 0.78, blue: 1.0))
                .buttonStyle(.plain)
                .accessibilityIdentifier("wumind.archive.undo")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(red: 0.12, green: 0.14, blue: 0.19).opacity(0.96))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
            )
            .shadow(color: Color.black.opacity(0.28), radius: 12, x: 0, y: 6)
            .padding(.horizontal, 18)
            .padding(.bottom, 22)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityIdentifier("wumind.archive.undoBanner")
        }
    }
}

struct WuMindKeyboardShortcutsView: View {
    let onNewChat: () -> Void
    let onGlobalSearch: () -> Void
    let onSelectTab: (WuMindWorkspaceView.WuMindMainTab) -> Void

    var body: some View {
        Group {
            Button("", action: onNewChat)
                .keyboardShortcut("n", modifiers: .command)
            Button("", action: onGlobalSearch)
                .keyboardShortcut("k", modifiers: .command)
            Button("") { onSelectTab(.chat) }
                .keyboardShortcut("1", modifiers: .command)
            Button("") { onSelectTab(.workbench) }
                .keyboardShortcut("2", modifiers: .command)
            Button("") { onSelectTab(.works) }
                .keyboardShortcut("3", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}

// MARK: - Sheet Content Nominal Wrappers

private struct WuMindProviderKeySheetContent: View {
    @ObservedObject var store: WuMindStore
    let provider: WuMindProvider
    let keyEditorService: AICompatibleChatService?

    var body: some View {
        if provider == .deepSeek {
            DeepSeekPlanKeyView(onSaved: {
                if store.channel == .ownAPI { store.selectProvider(.deepSeek) }
            })
        } else if let mp = provider.multiProvider {
            ProviderKeyView(provider: mp, initialService: keyEditorService) { configured in
                if configured && store.channel == .ownAPI {
                    store.selectProvider(provider)
                } else if !configured {
                    store.cachedModels[provider] = []
                }
                store.objectWillChange.send()
            }
        }
    }
}

private struct WuMindVideoStageSheetContent: View {
    let chatVideoStage: String?
    let showVideoStageFixture: Bool

    var body: some View {
        if let workID = chatVideoStage {
            WuMindChatVideoStage(workID: workID)
        } else if showVideoStageFixture {
            WuMindVideoGenerationStage(
                prompt: "东北农村带前后院子，镜头从稻田掠过。", isRunning: true,
                progress: 15, asset: nil, notice: nil, onStop: {}
            )
        }
    }
}

// MARK: - Shallow Presentation Host & ViewModifier Layers
//
// Splitting 35+ outer modifiers across two concrete View hosts (`WuMindWorkspaceView` and
// `WuMindWorkspacePresentationHost`) with small `ViewModifier` groups keeps every single
// synthesized generic `Body` type under ~12 nesting levels.

struct WuMindWorkspacePresentationHost: View {
    let navigationRoot: WuMindWorkspaceNavigationRoot
    let importEvents: WuMindWorkspaceImportAndEventsModifier
    let sheetsA: WuMindWorkspaceSheetsGroupAModifier
    let sheetsB: WuMindWorkspaceSheetsGroupBModifier

    var body: some View {
        navigationRoot
            .modifier(importEvents)
            .modifier(sheetsA)
            .modifier(sheetsB)
    }
}

struct WuMindWorkspaceImportAndEventsModifier: ViewModifier {
    @ObservedObject var store: WuMindStore
    let allowedUploadTypes: [UTType]
    let isTemporaryChat: Bool
    @Binding var showingPhotoPicker: Bool
    @Binding var pickedPhotoItem: PhotosPickerItem?
    @Binding var showingFileImporter: Bool
    let onOwnerChanged: (String) -> Void
    let onConversationChanged: (UUID?) -> Void
    let onTemporaryChatChanged: (Bool) -> Void
    let onImportedFiles: (Result<[URL], Error>) -> Void
    let onPickedPhoto: (PhotosPickerItem) -> Void

    func body(content: Content) -> some View {
        content
            .background(
                Color.clear
                    .photosPicker(isPresented: $showingPhotoPicker, selection: $pickedPhotoItem, matching: .images)
            )
            .onChange(of: store.currentStorageOwnerID, perform: onOwnerChanged)
            .onChange(of: store.activeConversationID, perform: onConversationChanged)
            .onChange(of: isTemporaryChat, perform: onTemporaryChatChanged)
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: allowedUploadTypes,
                allowsMultipleSelection: true,
                onCompletion: onImportedFiles
            )
            .onChange(of: pickedPhotoItem) { item in
                guard let item else { return }
                onPickedPhoto(item)
            }
    }
}

struct WuMindWorkspaceSheetsGroupAModifier: ViewModifier {
    @ObservedObject var store: WuMindStore
    let isTemporaryChat: Bool
    @Binding var showingInChatConnectors: Bool
    @Binding var showingPhotoPicker: Bool
    @Binding var showingCamera: Bool
    @Binding var showingFileImporter: Bool
    @Binding var showingGitHub: Bool
    @Binding var showingSkills: Bool
    @Binding var showingGeminiVoice: Bool
    @Binding var showingRealtimeCall: Bool
    @Binding var comparingTurn: WuMindTurn?
    @Binding var openModelHubAfterComparison: Bool
    @Binding var showingSharedMaterialsSheet: Bool
    @Binding var showingModelHub: Bool
    @Binding var keyAfterModelHub: WuMindProvider?
    @Binding var showingKeyFor: WuMindProvider?
    @Binding var keyEditorService: AICompatibleChatService?
    @Binding var showingWallet: Bool
    let onLaunchWorkbenchTool: (WuMindWorkspaceView.ToolboxDestination) -> Void
    let onOpenTool: (WuMindWorkspaceView.ToolboxDestination) -> Void
    let onCapturedCameraImage: (UIImage) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showingInChatConnectors) {
                WuMindInChatConnectorsSheet(
                    store: store,
                    onPickPhoto: {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            showingPhotoPicker = true
                        }
                    },
                    onTakePhoto: {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                showingCamera = true
                            } else {
                                ToastCenter.shared.show("当前设备不支持相机，已为你打开相册图片", style: .error)
                                showingPhotoPicker = true
                            }
                        }
                    },
                    onPickFile: {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            showingFileImporter = true
                        }
                    },
                    onOpenFullGitHub: {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            showingGitHub = true
                        }
                    },
                    onOpenCustomizations: {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            showingSkills = true
                        }
                    },
                    onOpenTool: { dest in
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            onLaunchWorkbenchTool(dest)
                        }
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .fullScreenCover(isPresented: $showingCamera) {
                CameraPicker(onImage: onCapturedCameraImage)
                    .ignoresSafeArea()
            }
            .fullScreenCover(isPresented: $showingGeminiVoice) {
                WuMindGeminiVoiceView(
                    isTemporaryChat: isTemporaryChat,
                    onCommitExchange: { q, a in
                        store.appendCompletedVoiceExchange(question: q, answer: a)
                    }
                )
            }
            .fullScreenCover(isPresented: $showingRealtimeCall) {
                AILiveCallView(autoConnectOnAppear: true, isTemporaryChat: isTemporaryChat) {
                    showingRealtimeCall = false
                }
            }
            .sheet(item: $comparingTurn, onDismiss: {
                if openModelHubAfterComparison {
                    openModelHubAfterComparison = false
                    showingModelHub = true
                }
            }) { turn in
                if let cid = store.activeConversationID {
                    WuMindCompareTurnSheet(
                        store: store,
                        conversationID: cid,
                        turn: turn,
                        onOpenModelHub: {
                            openModelHubAfterComparison = true
                            comparingTurn = nil
                        }
                    )
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                }
            }
            .sheet(isPresented: $showingSharedMaterialsSheet) {
                if let convo = store.activeConversation {
                    WuMindSharedMaterialsSheet(store: store, conversation: convo)
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                }
            }
            .sheet(isPresented: $showingModelHub, onDismiss: {
                if let provider = keyAfterModelHub {
                    keyAfterModelHub = nil
                    showingKeyFor = provider
                }
            }) {
                WuMindModelHubSheet(
                    store: store,
                    onEditKey: { provider, service in
                        keyEditorService = service
                        keyAfterModelHub = provider
                        showingModelHub = false
                    },
                    onOpenTool: { dest in
                        showingModelHub = false
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 240_000_000)
                            onOpenTool(dest)
                        }
                    },
                    onOpenWallet: {
                        showingModelHub = false
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 240_000_000)
                            showingWallet = true
                        }
                    }
                )
            }
    }
}

struct WuMindWorkspaceSheetsGroupBModifier: ViewModifier {
    @ObservedObject var store: WuMindStore
    @Binding var showingSkills: Bool
    @Binding var showingGitHub: Bool
    @Binding var showingProjects: Bool
    @Binding var showingSchedules: Bool
    @Binding var showingSettings: Bool
    @Binding var showingSync: Bool
    @Binding var showingWallet: Bool
    @Binding var showingModelHub: Bool
    @Binding var showingKeyFor: WuMindProvider?
    @Binding var keyEditorService: AICompatibleChatService?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showingSkills) {
                WuMindCustomizationsSheet(store: store) {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        showingGitHub = true
                    }
                }
            }
            .sheet(isPresented: $showingProjects) {
                WuMindProjectsSheet(store: store)
            }
            .sheet(isPresented: $showingSchedules) {
                WuMindSchedulesSheet(store: store)
            }
            .sheet(isPresented: $showingSettings) {
                WuMindSettingsSheet(
                    store: store,
                    onOpenWallet: {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            showingWallet = true
                        }
                    },
                    onOpenCustomizations: {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            showingSkills = true
                        }
                    },
                    onOpenProjects: {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            showingProjects = true
                        }
                    },
                    onOpenSchedules: {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            showingSchedules = true
                        }
                    },
                    onOpenModelHub: {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            showingModelHub = true
                        }
                    },
                    onOpenSync: {
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 220_000_000)
                            showingSync = true
                        }
                    }
                )
            }
            .sheet(isPresented: $showingSync) {
                WuMindSyncSheet(store: store)
            }
            .sheet(isPresented: $showingGitHub) {
                WuMindGitHubSheet(store: store)
            }
            .sheet(isPresented: $showingWallet) {
                WuMindWalletSheet(store: store)
            }
            .sheet(item: $showingKeyFor, onDismiss: {
                keyEditorService = nil
                store.objectWillChange.send()
            }) { provider in
                WuMindProviderKeySheetContent(
                    store: store,
                    provider: provider,
                    keyEditorService: keyEditorService
                )
            }
    }
}

struct WuMindWorkspaceSheetsGroupCModifier: ViewModifier {
    @ObservedObject var store: WuMindStore
    let horizontalSizeClass: UserInterfaceSizeClass?
    let splitArtifactPreview: Bool
    let isTemporaryChat: Bool
    let turns: [WuMindTurn]
    @Binding var chatVideoStage: String?
    @Binding var showVideoStageFixture: Bool
    @Binding var chatBuildPreview: WuMindLocalWork?
    @Binding var editAfterPreview: WuMindWorkspaceView.ToolboxDestination?
    @Binding var showingGlobalSearch: Bool
    @Binding var showingOutlineSheet: Bool
    @Binding var scrollToTurnID: UUID?
    @Binding var showingMyWorks: Bool
    @Binding var pendingWorksHighlightID: String?
    @Binding var showingArchivedSheet: Bool
    @Binding var selectedMainTab: WuMindWorkspaceView.WuMindMainTab
    @Binding var drawerOpen: Bool
    let onOpenTool: (WuMindWorkspaceView.ToolboxDestination) -> Void
    let onExitTemporaryChat: () -> Void

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: Binding(
                get: { chatVideoStage != nil || showVideoStageFixture },
                set: { if !$0 { chatVideoStage = nil; showVideoStageFixture = false } }
            )) {
                WuMindVideoStageSheetContent(
                    chatVideoStage: chatVideoStage,
                    showVideoStageFixture: showVideoStageFixture
                )
            }
            .sheet(item: Binding(
                get: { (horizontalSizeClass == .regular && !AppStore.isDemo && splitArtifactPreview) ? nil : chatBuildPreview },
                set: { chatBuildPreview = $0 }
            ), onDismiss: {
                if let destination = editAfterPreview {
                    editAfterPreview = nil
                    onOpenTool(destination)
                }
            }) { work in
                WuMindChatArtifactPreview(work: work, onReopenPPT: { deck, id in
                    WuMindPPTWorkflowStore.shared.loadExternalDeck(deck, workID: id)
                    editAfterPreview = .ppt
                    chatBuildPreview = nil
                }, onReopenScene3D: { json, id in
                    WuMindSpatial3DStore.shared.openProjectJSON(json, linkedWorkID: id)
                    editAfterPreview = .spatial3d
                    chatBuildPreview = nil
                })
            }
            .sheet(isPresented: $showingGlobalSearch) {
                WuMindGlobalSearchSheet(
                    store: store,
                    onOpenConversation: { convoID in
                        if isTemporaryChat { onExitTemporaryChat() }
                        store.openConversation(convoID)
                        selectedMainTab = .chat
                        drawerOpen = false
                    },
                    onOpenWork: { work in
                        pendingWorksHighlightID = work.id
                        showingMyWorks = true
                    },
                    onOpenWorkLog: {
                        AppDelegate.pendingRoute = "workLog"
                        NotificationCenter.default.post(name: .openRoute, object: nil)
                    }
                )
            }
            .sheet(isPresented: $showingOutlineSheet) {
                WuMindConversationOutlineSheet(
                    title: store.activeConversation?.title ?? "当前对话",
                    turns: turns,
                    onSelectTurn: { turnID in
                        showingOutlineSheet = false
                        scrollToTurnID = turnID
                    }
                )
            }
            .sheet(isPresented: $showingMyWorks, onDismiss: {
                pendingWorksHighlightID = nil
            }) {
                WuMindWorksView(
                    initialFilter: nil,
                    initialWorkID: pendingWorksHighlightID,
                    onReopenPPT: { deck, workID in
                        WuMindPPTWorkflowStore.shared.loadExternalDeck(deck, workID: workID)
                        onOpenTool(.ppt)
                    },
                    onReopenScene3D: { json, workID in
                        WuMindSpatial3DStore.shared.openProjectJSON(json, linkedWorkID: workID)
                        onOpenTool(.spatial3d)
                    }
                )
            }
            .sheet(isPresented: $showingArchivedSheet) {
                WuMindArchivedConversationsSheet(
                    store: store,
                    onOpenConversation: { convoID in
                        store.openConversation(convoID)
                        selectedMainTab = .chat
                        showingArchivedSheet = false
                        drawerOpen = false
                    }
                )
            }
    }
}

struct WuMindWorkspaceAlertsModifier: ViewModifier {
    @ObservedObject var store: WuMindStore
    let headerModelTitle: String
    @Binding var renamingConversation: WuMindConversation?
    @Binding var renameDraft: String
    @Binding var editingTurn: WuMindTurn?
    @Binding var editTurnDraft: String
    @Binding var showChatBuildConfirmation: Bool
    @Binding var selectedChatBuild: WuMindChatBuild?
    @Binding var chatBuildMediaRoute: WuMindChatBuildService.MediaRoute?
    @Binding var confirmingTemporaryOfflineSend: Bool
    @Binding var confirmingClearAll: Bool
    let onBeginRequest: () -> Void
    let onApproveTemporaryOfflineSend: () -> Void

    func body(content: Content) -> some View {
        content
            .alert("重命名对话", isPresented: Binding(
                get: { renamingConversation != nil },
                set: { if !$0 { renamingConversation = nil } }
            )) {
                TextField("对话标题", text: $renameDraft)
                Button("保存") {
                    if let convo = renamingConversation {
                        store.renameConversation(convo.id, title: renameDraft)
                    }
                    renamingConversation = nil
                }
                Button("取消", role: .cancel) { renamingConversation = nil }
            }
            .alert("编辑提问并重新生成", isPresented: Binding(
                get: { editingTurn != nil },
                set: { if !$0 { editingTurn = nil } }
            )) {
                TextField("修改后的提问内容", text: $editTurnDraft)
                Button("重新生成") {
                    if let target = editingTurn,
                       let cid = store.activeConversationID {
                        let clean = editTurnDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty {
                            store.editAndBranchTurn(conversationID: cid, turnID: target.id, newQuestion: clean)
                        }
                    }
                    editingTurn = nil
                }
                Button("取消", role: .cancel) { editingTurn = nil }
            } message: {
                Text("原回答会自动保留在版本分支中，可随时切回对比。")
            }
            .alert("开始生成作品？", isPresented: $showChatBuildConfirmation) {
                Button("生成", action: onBeginRequest)
                Button("取消", role: .cancel) {
                    selectedChatBuild = nil
                    chatBuildMediaRoute = nil
                }
            } message: {
                if case .footage = chatBuildMediaRoute {
                    Text("将在本机用原始素材生成新的 MP4，可在对话中预览或分享。")
                } else {
                    Text("将使用 \(chatBuildMediaRoute?.confirmation ?? headerModelTitle)，可能按该通道计费。完成后在这条对话预览，也可在「作品」找到。")
                }
            }
            .alert("临时聊天不执行联网搜索", isPresented: $confirmingTemporaryOfflineSend) {
                Button("不联网继续", action: onApproveTemporaryOfflineSend)
                Button("取消", role: .cancel) {}
            } message: {
                Text("退出临时聊天后可使用联网搜索，或继续接受不联网的回答。")
            }
            .confirmationDialog("清空所有 Yong 历史对话？", isPresented: $confirmingClearAll, titleVisibility: .visible) {
                Button("清空全部历史", role: .destructive) {
                    store.stopGeneration()
                    store.deleteAllConversations()
                }
            } message: {
                Text("此操作只删除本机聊天记录，不会影响 API Key 或值班数据。")
            }
    }
}

struct WuMindWorkspaceLifecycleModifier: ViewModifier {
    @ObservedObject var store: WuMindStore
    let scenePhase: ScenePhase
    let archiveUndoTarget: (id: UUID, title: String)?
    let onUndoArchive: (UUID) -> Void
    let onShortcutNewChat: () -> Void
    let onShortcutGlobalSearch: () -> Void
    let onSelectMainTab: (WuMindWorkspaceView.WuMindMainTab) -> Void
    let onAppear: () -> Void
    let onDutyDraftNotification: () -> Void
    let onPromptDraftNotification: () -> Void
    let onDeepLinkNotification: () -> Void
    let onDisappear: () -> Void

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                WuMindArchiveUndoBannerView(target: archiveUndoTarget, onUndo: onUndoArchive)
            }
            .background {
                WuMindKeyboardShortcutsView(
                    onNewChat: onShortcutNewChat,
                    onGlobalSearch: onShortcutGlobalSearch,
                    onSelectTab: onSelectMainTab
                )
            }
            .onAppear(perform: onAppear)
            .onReceive(NotificationCenter.default.publisher(for: .wumindOpenWithDutyDraft)) { _ in
                onDutyDraftNotification()
            }
            .onReceive(NotificationCenter.default.publisher(for: .wumindOpenWithPromptDraft)) { _ in
                onPromptDraftNotification()
            }
            .onReceive(NotificationCenter.default.publisher(for: .wumindOpenDeepLink)) { _ in
                onDeepLinkNotification()
            }
            .task(id: scenePhase) {
                guard scenePhase == .active, !AppStore.isDemo else { return }
                await store.reconcileBackgroundTasks()
            }
            .onDisappear(perform: onDisappear)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("deepseek.chat")
    }
}
