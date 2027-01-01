import SwiftUI
import UIKit

@MainActor
struct DutyPlannerTrial: View {
    @EnvironmentObject private var store: AppStore
    @State private var chosenDay: DayKey?
    @State private var name = ""
    @State private var returnDay: DayKey?
    let today: DayKey

    var body: some View {
        if store.role == .manager {
            Label("管理视图仅查看全员班表。换班推演需个人排班。", systemImage: "person.2")
        } else if let me = store.myRosterName {
            let days = store.mySchedule.keys.filter {
                $0 >= today && store.publishedDays.contains($0) && !DayRules.posts(store.mySchedule[$0], matcher: store.matcher).isEmpty
            }.sorted()
            if let day = chosenDay.flatMap({ days.contains($0) ? $0 : nil }) ?? days.first {
                let choices = DutyPlannerSource.candidates(store: store, day: day, today: today)
                let candidate = choices.first { $0.name == name }
                Text("如果我换出这个班").font(.title2.weight(.semibold))
                VStack(alignment: .leading, spacing: 8) {
                    Text("我的班次").font(.subheadline).foregroundStyle(.secondary)
                    Picker("我的班次", selection: Binding(get: { day }, set: { chosenDay = $0; name = ""; returnDay = nil })) {
                        ForEach(days, id: \.self) { date in
                            Text("\(date.month)月\(date.day)日  \(store.mySchedule[date] ?? "")").tag(date)
                        }
                    }
                    Divider()
                    Text("接替人").font(.subheadline).foregroundStyle(.secondary)
                    Picker("接替人", selection: $name) {
                        Text("暂时无人接替").tag("")
                        ForEach(choices, id: \.name) { person in
                            Text("\(person.name) · \(person.thatDay)").tag(person.name)
                        }
                    }.onChange(of: name) { _ in returnDay = nil }
                    if let candidate {
                        Divider()
                        Text("我来还班").font(.subheadline).foregroundStyle(.secondary)
                        Picker("我来还班", selection: $returnDay) {
                            Text("仅单向代班").tag(nil as DayKey?)
                            ForEach(candidate.returnDays.filter(store.publishedDays.contains), id: \.self) { value in
                                Text("\(value.month)月\(value.day)日  \(store.roster[candidate.name]?[value] ?? "")").tag(Optional(value))
                            }
                        }
                        Text("近 30 天工作 \(candidate.recentWork) 天 · 接班后连班 \(candidate.consecutiveStreak) 天")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if choices.isEmpty {
                        Text("未找到同时符合岗位、休息及相邻班次条件的接替人。").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .pickerStyle(.menu).labelsHidden().card()
                impact(day: day, me: me, choices: choices)
                NavigationLink { SwapHelperView(day: day) } label: {
                    Label("打开换班助手", systemImage: "arrow.left.arrow.right").frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.borderedProminent)
            } else {
                Label("班表中未找到今天及以后的个人在岗班次。请先同步班表。", systemImage: "calendar")
            }
        } else {
            Label("尚未匹配个人姓名，请先核对排班来源和姓名。", systemImage: "person.crop.circle.badge.questionmark")
        }
    }

    private func impact(day: DayKey, me: String, choices: [SwapCandidate]) -> some View {
        let trial = DutyPlanner.trial(day: day, me: me, substitute: name.isEmpty ? nil : name, eligible: choices,
                                      returnDay: returnDay, mine: store.mySchedule, roster: store.roster,
                                      published: store.publishedDays, matcher: store.matcher, today: today)
        return VStack(alignment: .leading, spacing: 12) {
            Label("岗位覆盖变化", systemImage: "person.2").font(.headline)
            ForEach(Array(trial.changes.enumerated()), id: \.offset) { _, change in
                Divider()
                Text("\(change.day.month)月\(change.day.day)日  \(change.post)").font(.headline)
                Text("\(change.from)  →  \(change.to)")
                Text("\(change.before) 人 → \(change.after) 人  " + (change.after == 0 ? "该岗位将无人覆盖" : change.after < change.before ? "人数减少" : "人数不变"))
                    .foregroundStyle(change.after < change.before ? DS.Palette.warning : DS.Palette.success)
            }
            ForEach(trial.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(DS.Palette.warning)
            }
            Text("仅模拟岗位人数，不更改班表或账本。接班资格和实际到岗请与本人确认。")
                .font(.footnote).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).card()
    }
}

@MainActor
struct DutyPlannerQuestions: View {
    @EnvironmentObject private var store: AppStore
    @State private var question = ""
    @State private var answer = ""
    @State private var submitted = ""
    @State private var checkedAt: Date?
    @FocusState private var focused: Bool
    let passes: DutyPlanner.Passes

    var body: some View {
        Label("仅查询本机记录", systemImage: "lock.shield").font(.headline)
        HStack(alignment: .bottom) {
            TextField("例如，明天谁值班？", text: $question, axis: .vertical)
                .lineLimit(1...4).accessibilityIdentifier("duty.planner.query").focused($focused).submitLabel(.search).onSubmit { ask(question) }
            Button { ask(question) } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title).frame(width: 44, height: 44)
            }.disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityLabel("查询")
        }.card()
        if let checkedAt {
            VStack(alignment: .leading, spacing: 12) {
                Text(submitted).font(.headline)
                Text(answer).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Divider()
                Button { ask(submitted) } label: {
                    Label("重新查询 · \(checkedAt.formatted(date: .omitted, time: .shortened))", systemImage: "arrow.clockwise")
                }.accessibilityIdentifier("duty.planner.repeat")
            }.frame(maxWidth: .infinity, alignment: .leading).card(tint: DS.Palette.accent)
        }
        let prompts = ["下一班谁值班？", "未来三天有岗位缺口吗？", "未来24小时数传有重叠吗？", "明天谁出差？"]
            + (store.role == .manager ? [] : ["本班还有什么待办？", "我明天上什么班？"])
        ForEach(prompts, id: \.self) { prompt in
            Button { ask(prompt) } label: {
                HStack { Text(prompt); Spacer(); Image(systemName: "arrow.up.left") }
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
        }
    }

    private func ask(_ text: String) {
        let value = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !value.isEmpty else { return }
        focused = false
        question = ""
        submitted = value
        let date = Date()
        answer = DutyPlannerSource.answer(value, store: store, now: date, passes: passes)
        checkedAt = date
    }
}

@MainActor
struct DutyPlannerHandover: View {
    @EnvironmentObject private var store: AppStore
    let now: Date
    let current: DayKey
    let passes: DutyPlanner.Passes
    @State private var selected: DayKey?
    @State private var execution: (day: DayKey, stamp: String, text: String?)?

    var body: some View {
        if store.role == .manager {
            Label("管理视图不读取个人交接稿。请切换到本人排班。", systemImage: "lock")
        } else if let me = store.myRosterName {
            let days = store.mySchedule.keys.filter { date in
                date <= current && !DayRules.posts(store.mySchedule[date], matcher: store.matcher).isEmpty
            }.sorted(by: >)
            if let day = selected.flatMap({ days.contains($0) ? $0 : nil }) ?? days.first,
               let shift = DutyPlannerSource.shift(store: store, day: day) {
                let next = DutyPlannerSource.shift(store: store, day: day.adding(days: 1, calendar: .app))
                let stamp = DutyExecutionSource.active(store, now: now)?.stamp ?? ""
                let summary = execution?.day == day && execution?.stamp == stamp ? execution?.text : nil
                let generated = DutyPlanner.draft(shift: shift, next: next, passes: passes, now: now,
                                                  calendar: .app, execution: summary)
                Picker("交接班次", selection: Binding(get: { day }, set: { selected = $0 })) {
                    ForEach(days, id: \.self) { date in
                        Text("\(date.description)  \(store.mySchedule[date] ?? "")").tag(date)
                    }
                }.pickerStyle(.menu)
                if day != current {
                    Label("查看过往班次。请核对当时的任务记录与计划。", systemImage: "clock.arrow.circlepath")
                        .font(.subheadline).foregroundStyle(DS.Palette.warning)
                }
                if DutyShiftReviewView.available(day, store: store) {
                    NavigationLink { DutyShiftReviewView(day: day) } label: {
                        Label("复盘本班记录", systemImage: "clock.arrow.2.circlepath").frame(minHeight: 44)
                    }
                }
                DutyDraftEditor(day: day, scope: DutyPlannerDrafts.scope(store), generated: generated)
                    .id(day)
                    .task(id: day.description + stamp + String(Int(now.timeIntervalSince1970 / 60))) {
                        let text = DutyExecutionSource.handover(store, from: shift.start, until: shift.end,
                                                               now: now, parsed: passes)
                        execution = (day, stamp, text)
                    }
                if let window = DutyWorkbench.window(on: shift.day, schedule: store.mySchedule, matcher: store.matcher,
                                                      handover: store.settings.dutyStart, calendar: .app), day == current {
                    NavigationLink { DutyHandoffView(window: window, personScope: me) } label: {
                        Label("打开交接班记录", systemImage: "book").frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.bordered)
                }
            } else {
                noShift
            }
        } else {
            noShift
        }
    }

    private var noShift: some View {
        VStack(alignment: .leading) {
            Label("尚未匹配到本人的排班，暂时无法创建个人交接稿。", systemImage: "person.crop.circle.badge.questionmark")
            NavigationLink { DayRosterView(day: current) } label: {
                Text("核对 \(current.description) 班表").frame(minHeight: 44)
            }
        }
    }
}

@MainActor
private struct DutyDraftEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scene
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var text = ""
    @State private var baseline = ""
    @State private var saved: DutyPlannerDrafts.Entry?
    @State private var status = ""
    @State private var loaded = false
    @State private var refresh = false
    @FocusState private var editing: Bool
    let day: DayKey
    let scope: String?
    let generated: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            editor
        }
        .onAppear { if !loaded { load() } }
        .onChange(of: generated) { updated in
            guard loaded else { return }
            if saved == nil, text == baseline, !editing {
                text = updated
                baseline = updated
            } else if text != updated {
                status = "交接内容有更新，已保留当前草稿。请核对后再重新生成。"
            }
        }
        .onDisappear { saveIfNeeded() }
        .onChange(of: scene) { if $0 != .active { saveIfNeeded() } }
    }

    @ViewBuilder private var editor: some View {
        Text("交接稿").font(.title2.weight(.semibold))
        if loaded {
            TextEditor(text: $text)
                .focused($editing)
                .scrollContentBackground(.hidden)
                .frame(minHeight: typeSize.isAccessibilitySize ? 440 : 290)
                .accessibilityLabel("编辑交接稿")
                .accessibilityIdentifier("duty.planner.draft")
                .card()
            if let saved {
                Text("已保存 \(saved.updatedAt.formatted(date: .abbreviated, time: .shortened)) · 仅在本机")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if text != baseline { Text("有未保存修改").font(.footnote).foregroundStyle(DS.Palette.warning) }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
            layout {
                Button { editing = false; save() } label: {
                    Label("保存", systemImage: "tray.and.arrow.down").frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.bordered).disabled(scope == nil)
                Button { editing = false; copyDraft() } label: {
                    Label("复制交接稿", systemImage: "doc.on.doc").frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.borderedProminent).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Button("按最新记录重新生成") { refresh = true }
                .frame(minHeight: 44)
                .confirmationDialog("用最新记录替换当前编辑内容？", isPresented: $refresh, titleVisibility: .visible) {
                    Button("重新生成", role: .destructive) { text = generated; status = "已更新，请核对后保存。" }
                }
            Text("依据排班、清单与数传计划生成。请核对姓名及敏感内容，保存或复制不会提交交接。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if !status.isEmpty { Text(status).font(.subheadline).foregroundStyle(.secondary) }
        if !loaded && !status.isEmpty { Button("重新读取") { load() } }
    }

    private func load() {
        do {
            if let scope { saved = try DutyPlannerDrafts.read(day: day, scope: scope) }
            text = saved?.text ?? generated
            baseline = text
            status = saved == nil ? "" : "已恢复本机草稿，可按最新班表重新生成。"
            loaded = true
        } catch {
            status = "原草稿读取失败，已停止写入。请解锁设备后重试。"
        }
    }

    private func saveIfNeeded() {
        if loaded, text != baseline { save() }
    }

    private func save() {
        guard let scope, scope == DutyPlannerDrafts.scope(store), loaded else { return }
        do {
            saved = try DutyPlannerDrafts.save(text, day: day, scope: scope, previous: saved)
            baseline = text
            status = "已保存到本机。"
        } catch {
            status = "保存失败或原草稿已在其他窗口更改。请先复制本稿，原记录未覆盖。"
        }
    }

    private func copyDraft() {
        guard !AppAccountManager.shared.isExternalRestricted, scope == DutyPlannerDrafts.scope(store) else { return }
        let safe = DutyHandoffView.redactedForShare(text)
        UIPasteboard.general.setItems([["public.utf8-plain-text": safe]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
        status = "已复制到本机，10 分钟后剪贴板到期。"
    }
}
