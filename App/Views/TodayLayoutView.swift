import SwiftUI

/// 今天页日期、今天的班、提醒横幅下面那些卡片
enum TodayCard: String, CaseIterable, Identifiable {
    case week, workLog, dutyInsight, tasks, changes, meeting, stats, favorites, upcoming, syncStatus

    // Older layouts stored "games" in both card order and hidden cards.
    // Retain its visibility preference now that the shortcut sits by the date.
    static let gamesShortcutKey = "games"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .week: return "接下来 7 天"
        case .workLog: return "工作留痕"
        case .dutyInsight: return "下次遥测、排班预警"
        case .tasks: return "今天的清单"
        case .changes: return "最近的排班变动"
        case .meeting: return "部门周工作台"
        case .stats: return "本月数字、常用功能"
        case .favorites: return "收藏的同事"
        case .upcoming: return "再往后两周"
        case .syncStatus: return "同步状态"
        }
    }

    var icon: String {
        switch self {
        case .week: return "calendar.day.timeline.left"
        case .workLog: return "camera"
        case .dutyInsight: return "antenna.radiowaves.left.and.right"
        case .tasks: return "checklist"
        case .changes: return "arrow.triangle.2.circlepath"
        case .meeting: return "rectangle.3.group.bubble"
        case .stats: return "chart.bar"
        case .favorites: return "star"
        case .upcoming: return "list.bullet"
        case .syncStatus: return "icloud"
        }
    }
}

extension AppSettings {
    /// 今天页卡片按自己排的顺序（新加的卡片按默认位置插进去）
    var todayCards: [TodayCard] {
        CardOrder.resolve(stored: todayCardOrder, defaults: TodayCard.allCases.map(\.rawValue)).compactMap(TodayCard.init)
    }
}

/// 今天页的卡片：可自由开关显示、一键上下调整顺序或开启拖拽排序
struct TodayLayoutView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var editMode: EditMode = .inactive
    @AppStorage("duty.quick.order.v1") private var shortcuts = ""

    private var cards: [TodayCard] {
        store.settings.todayCards
    }

    var body: some View {
        let cardLayout = textSize >= .xLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
            : AnyLayout(HStackLayout(spacing: DS.Space.s))
        List {
            Section("日期旁的快捷入口") {
                Toggle(isOn: binding(TodayCard.gamesShortcutKey)) {
                    Label("游戏", systemImage: "gamecontroller")
                }
                .accessibilityIdentifier("today.layout.games")
            }
            Section {
                ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                    let shown = !store.settings.hiddenTodayCards.contains(card.rawValue)
                    cardLayout {
                        HStack(spacing: DS.Space.s) {
                            IconBadge(icon: card.icon, color: shown ? nil : .secondary, size: 32)
                            Text(card.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(shown ? Color.primary : Color.secondary)
                        }
                        if textSize < .xLarge { Spacer(minLength: 4) }
                        if editMode == .inactive {
                            HStack(spacing: 8) {
                                HStack(spacing: 4) {
                                    Button { moveCard(card, delta: -1) } label: {
                                        Image(systemName: "chevron.up")
                                            .accessibilityLabel("上移\(card.title)")
                                            .font(.caption2.weight(.bold))
                                            .frame(minWidth: 44, minHeight: 44)
                                            .background(DS.Palette.surfaceSunken, in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(index == 0)
                                    Button { moveCard(card, delta: 1) } label: {
                                        Image(systemName: "chevron.down")
                                            .accessibilityLabel("下移\(card.title)")
                                            .font(.caption2.weight(.bold))
                                            .frame(minWidth: 44, minHeight: 44)
                                            .background(DS.Palette.surfaceSunken, in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(index >= cards.count - 1)
                                }
                                .foregroundStyle(.secondary)
                                Toggle("显示\(card.title)", isOn: binding(card.rawValue))
                                    .labelsHidden()
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onMove { from, to in
                    var visible = cards.map(\.rawValue)
                    visible.move(fromOffsets: from, toOffset: to)
                    store.settings.todayCardOrder = visible
                }
            } header: {
                Text("显示的卡片 \(cards.filter { !store.settings.hiddenTodayCards.contains($0.rawValue) }.count)/\(cards.count)")
            } footer: {
                Text("点上下箭头可微调顺序，或点右上角「拖拽排序」快速重排。")
            }

            Section {
                ForEach(DutyShortcut.read(shortcuts)) { item in
                    Label(item.label, systemImage: item.symbol)
                }
                .onMove { from, to in
                    var arranged = DutyShortcut.read(shortcuts)
                    arranged.move(fromOffsets: from, toOffset: to)
                    shortcuts = arranged.map(\.rawValue).joined(separator: ",")
                }
            } header: {
                Text("常用功能顺序")
            } footer: {
                Text("轻点右上角「拖拽排序」，或在首页长按快捷入口置顶。")
            }

            if !shortcuts.isEmpty || !store.settings.todayCardOrder.isEmpty || !store.settings.hiddenTodayCards.isEmpty {
                Section {
                    ConfirmButton(title: "恢复默认顺序并全部显示",
                                  message: "将重排今天页，并重新显示已隐藏的卡片和游戏入口。", role: nil) {
                        withAnimation(DS.Motion.snappy) {
                            shortcuts = ""
                            store.settings.todayCardOrder = []
                            store.settings.hiddenTodayCards = []
                        }
                    }
                }
            }
        }
        .environment(\.editMode, $editMode)
        .appList()
        .navigationTitle("今天页的卡片")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(editMode == .active ? "完成" : "拖拽排序") {
                    withAnimation(DS.Motion.snappy) {
                        editMode = editMode == .active ? .inactive : .active
                    }
                }
            }
        }
    }

    private func moveCard(_ card: TodayCard, delta: Int) {
        var visible = cards.map(\.rawValue)
        guard let i = visible.firstIndex(of: card.rawValue) else { return }
        let target = i + delta
        guard visible.indices.contains(target) else { return }
        withAnimation(DS.Motion.snappy) {
            visible.swapAt(i, target)
            store.settings.todayCardOrder = visible
        }
    }

    private func binding(_ key: String) -> Binding<Bool> {
        Binding(get: { !store.settings.hiddenTodayCards.contains(key) }, set: { on in
            var hidden = store.settings.hiddenTodayCards.filter { $0 != key }
            if !on { hidden.append(key) }
            store.settings.hiddenTodayCards = hidden
        })
    }
}
