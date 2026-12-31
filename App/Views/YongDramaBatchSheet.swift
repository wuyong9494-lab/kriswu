import SwiftUI

/// Select an explicit shot range and an episode cap before starting a batch.
@MainActor
struct YongDramaBatchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var drama = WuMindShortDramaStore.shared
    @ObservedObject private var chat = WuMindStore.shared
    @State private var selected: Set<UUID> = []
    @State private var capText = ""
    @State private var initialized = false
    @State private var approval = false
    @State private var approvedQuote = ""
    let started: () -> Void

    private var eligible: [WuMindDramaShot] {
        drama.project.shots.filter { !$0.isRendered && !$0.isLocked && !$0.hasPendingVideo }
    }

    private var amount: Double? {
        let raw = capText.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard raw.range(of: #"^[0-9]{1,8}([.][0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let value = Double(raw), value > 0 else { return nil }
        return value
    }

    private var quote: Double { drama.estimatedRemainingBatchCost(using: chat, only: selected).yuan }
    private var channel: String { chat.channel == .managed ? "Yong 内置" : "自有通道" }
    private var available: Double { (amount ?? 0) - drama.shownSpentYuan - drama.outstandingBudgetYuan }
    private var issues: Bool {
        eligible.contains { shot in
            guard selected.contains(shot.id) else { return false }
            if shot.continuityIssue(in: drama.project) != nil { return true }
            if chat.channel == .managed { return drama.resolvedManagedVideoModel(for: shot) == nil }
            return drama.ownUnavailableReason(for: shot.preferredEngine) != nil
        }
    }

    private func model(_ shot: WuMindDramaShot) -> String {
        if chat.channel == .managed { return drama.resolvedManagedVideoModel(for: shot)?.displayName ?? "请重新选模型" }
        return drama.selectedOwnRoute(shot.preferredEngine)?.title ?? "请配置自有通道"
    }

    private var quoteIdentity: String {
        let rows = eligible.filter { selected.contains($0.id) }.map { $0.id.uuidString + model($0) }
        return [drama.project.id.uuidString, chat.managedSessionID.uuidString, channel,
                rows.joined(separator: "|"), capText, String(quote)].joined(separator: "\n")
    }

    private var valid: Bool {
        !selected.isEmpty && selected.isSubset(of: Set(eligible.map(\.id))) && !issues &&
        quote.isFinite && quote > 0 && amount != nil && quote <= available + 0.0000001 &&
        !drama.isUpdatingBudget && !drama.isBatchShooting && !drama.isRunningFullPipeline
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Button("先试一镜") { selected = Set(eligible.prefix(1).map(\.id)) }
                        Spacer()
                        Button(selected.count == eligible.count ? "取消全选" : "全选") {
                            selected = selected.count == eligible.count ? [] : Set(eligible.map(\.id))
                        }
                    }.buttonStyle(.borderless)
                    ForEach(eligible) { shot in
                        Button {
                            if !selected.insert(shot.id).inserted { selected.remove(shot.id) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected.contains(shot.id) ? "checkmark.circle.fill" : "circle")
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(shot.title).foregroundStyle(.primary)
                                    Text(model(shot)).font(.footnote).foregroundStyle(.secondary)
                                    if let issue = shot.continuityIssue(in: drama.project) {
                                        Text(issue).font(.footnote).foregroundStyle(.orange)
                                    }
                                }
                                Spacer()
                                Text(String(format: "¥%.2f", drama.estimatedRemainingBatchCost(using: chat, only: [shot.id]).yuan))
                                    .font(.subheadline.monospacedDigit())
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }
                    }
                } header: { Text("\(channel) · 已选 \(selected.count) 镜") }
                  footer: { Text("已锁定、已出片及待确认的镜头不会重复提交。") }
                Section {
                    HStack {
                        Text("本集总上限 ¥")
                        TextField("输入金额", text: $capText)
                            .multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                            .accessibilityIdentifier("ai.drama.batch.cap")
                    }
                    LabeledContent("已用及预留", value: String(format: "¥%.2f", drama.shownSpentYuan + drama.outstandingBudgetYuan))
                    LabeledContent("所选视频预估", value: String(format: "¥%.2f", quote))
                    if issues { Text("存在未配置模型，请先回到分镜检查。").foregroundStyle(.orange) }
                    if amount != nil && quote > available { Text("超出可用预算，请减少镜头或调整总上限。").foregroundStyle(.orange) }
                    if let error = drama.lastError { Text(error).foregroundStyle(.red) }
                } header: { Text("费用核对") }
                  footer: {
                      Text(chat.channel == .managed
                           ? "图片、音频与质检另计。预算不足时停止新任务。"
                           : "自有上限按本机媒体估价控制。实际费用、编剧和其他调用以服务商账单为准。")
                  }
                Button("改为 720P 试拍设置，不提交") {
                    drama.applyFastModePreset()
                    dismiss()
                }.disabled(drama.isUpdatingBudget)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("选择拍摄镜头")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(drama.isUpdatingBudget)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("核对 \(selected.count) 镜") {
                        approvedQuote = quoteIdentity
                        approval = true
                    }.disabled(!valid)
                }
            }
            .interactiveDismissDisabled(drama.isUpdatingBudget)
            .alert("确认生成 \(selected.count) 镜？", isPresented: $approval) {
                Button("取消", role: .cancel) {}
                Button("确认并提交") { submit() }
            } message: {
                Text(channel + String(format: " · 视频约 ¥%.2f，本集总上限 ¥%.2f。", quote, amount ?? 0))
            }
            .onAppear {
                guard !initialized else { return }
                initialized = true
                selected = Set(eligible.prefix(1).map(\.id))
                if let limit = drama.project.budgetCapYuan { capText = String(format: "%.2f", limit) }
            }
            .onChange(of: drama.project.id) { _ in dismiss() }
            .onChange(of: chat.managedSessionID) { _ in dismiss() }
        }
    }

    private func submit() {
        guard let limit = amount, valid, approvedQuote == quoteIdentity else {
            drama.lastError = "费用、通道或镜头已变更，请重新核对。"
            return
        }
        let approved = approvedQuote
        let selection = selected
        drama.setBudgetThenProduce(limit) {
            guard approved == quoteIdentity, selection == selected else {
                drama.lastError = "拍摄范围已改变，请重新核对。"
                return
            }
            drama.shootAllUnrenderedShots(only: selection)
            started()
            dismiss()
        }
    }
}
