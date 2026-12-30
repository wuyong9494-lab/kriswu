import SwiftUI

/// Snapshot the items upon opening. Never reapply a decision to a different user's
/// item, or to one edited since the meeting preview was displayed.
struct WeeklyDecisionsView: View {
    enum Decision: String, CaseIterable {
        case done = "完成", delay = "延期", discuss = "待协调"
    }
    struct Draft: Identifiable {
        let id = UUID()
        let owner: String
        let epoch: Int
        let works: [WeeklyWork]
    }
    let draft: Draft
    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var account = AppAccountManager.shared
    @State private var decisions = [Int: Decision]()
    @State private var errors = [Int: String]()
    @State private var saved = Set<Int>()
    @State private var busy = false
    @State private var reviewing = false
    @State private var discard = false

    private var valid: Bool {
        guard let me = store.weeklyPlannerMe else { return false }
        return store.weeklyPlannerSessionEpoch == draft.epoch && store.isWeeklyPlannerSignedIn
          && !store.weeklyPlannerNeedsRelogin && me.userID == draft.owner
          && me.approved && me.active && !me.deleted && !account.isExternalRestricted
    }

    var body: some View {
        NavigationStack {
            List {
                if !valid {
                    Text("部门身份已变更，请关闭并重新进入。")
                } else {
                    if !saved.isEmpty {
                        Label("已保存 \(saved.count) 项", systemImage: "checkmark.circle")
                            .foregroundStyle(DS.Palette.success)
                    }
                    Section {
                        ForEach(draft.works) { work in
                            if !saved.contains(work.id) && (!reviewing || decisions[work.id] != nil) {
                                row(work)
                            }
                        }
                    } header: {
                        Text(reviewing ? "待写入 · \(decisions.count) 项" : "选择需要变更的工作")
                    } footer: {
                        Text("完成将进度设为 100%。延期保留进度。待协调只追加例会备注。")
                    }
                }
            }
            .appList()
            .navigationTitle(reviewing ? "确认变更" : "记录例会结论")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                if valid && !decisions.isEmpty {
                    Button {
                        if reviewing { submit() } else { reviewing = true }
                    } label: {
                        Text(busy ? "正在逐项保存…" : (reviewing ? "确认保存 \(decisions.count) 项" : "核对 \(decisions.count) 项变更"))
                    }
                    .buttonStyle(DSButtonStyle(fullWidth: true))
                    .disabled(busy || store.isSyncingWeeklyPlanner)
                    .padding().background(.regularMaterial)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(reviewing ? "返回" : "关闭") {
                        if reviewing { reviewing = false }
                        else if valid && !decisions.isEmpty { discard = true }
                        else { dismiss() }
                    }.disabled(busy)
                    .confirmationDialog("放弃未保存的变更？", isPresented: $discard) {
                        Button("放弃", role: .destructive) { dismiss() }
                    }
                }
            }
            .onChange(of: valid) { if !$0 { dismiss() } }
            .interactiveDismissDisabled(busy || (valid && !decisions.isEmpty))
        }
    }

    private func row(_ work: WeeklyWork) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(work.title).font(.headline)
            Text([work.ownerName ?? "", work.status.label, "\(work.progress)%"].filter { !$0.isEmpty }.joined(separator: " · "))
                .foregroundStyle(.secondary).font(.footnote)
            if reviewing, let choice = decisions[work.id] {
                Label(choice.rawValue, systemImage: "arrow.right")
                    .foregroundStyle(DS.Palette.accent)
            } else {
                Picker("结论", selection: Binding<Decision?>(
                    get: { decisions[work.id] },
                    set: { decisions[work.id] = $0; errors[work.id] = nil }
                )) {
                    Text("保持原状").tag(Decision?.none)
                    ForEach(Decision.allCases, id: \.self) { item in Text(item.rawValue).tag(Optional(item)) }
                }.pickerStyle(.menu)
            }
            if let error = errors[work.id] {
                Text(error).foregroundStyle(DS.Palette.danger).font(.callout)
            }
        }
    }

    private func submit() {
        guard valid, !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false; reviewing = false }
            for work in draft.works {
                guard valid, !Task.isCancelled else { return }
                guard let action = decisions[work.id] else { continue }
                guard let latest = store.weeklyPlanner.snapshot.works.first(where: { $0.id == work.id }),
                      latest == work, WeeklyPermissions.canEditWork(me: store.weeklyPlannerMe, work: latest) else {
                    errors[work.id] = "内容或权限发生变化，请重新打开核对。"
                    continue
                }
                let ok: Bool
                switch action {
                case .done, .delay:
                    ok = await store.quickUpdateWeeklyWork(latest, status: action == .done ? .completed : .delayed)
                case .discuss:
                    let note = latest.meetingNote ?? ""
                    if note.components(separatedBy: .newlines).contains("待协调") {
                        ok = true
                    } else {
                        ok = await store.saveWeeklyWorkMeetingNote(latest, note: note.isEmpty ? "待协调" : note + "\n待协调")
                    }
                }
                if ok {
                    decisions[work.id] = nil
                    saved.insert(work.id)
                } else {
                    errors[work.id] = "未确认保存，请刷新核对后再试。"
                }
            }
        }
    }
}
