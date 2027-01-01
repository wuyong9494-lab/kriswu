import SwiftUI

@MainActor
struct DutyOrbitPicker: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var bookmarks: DutyOrbitBookmarks
    @Environment(\.dismiss) private var dismiss
    let ids: [String]
    private let labels: [String: String]
    let publicCatalog: Bool
    let apply: (DutyOrbitSelection) -> Void
    @State private var draft: DutyOrbitSelection
    @State private var filter = DutyOrbitSelection.Group.all
    @State private var query = ""
    @State private var computing = false
    @State private var slots = [String: Set<String>]()
    @State private var message: String?
    @State private var replace: String?

    init(tracks: [DutyGlobe.Track], initial: DutyOrbitSelection, publicCatalog: Bool, apply: @escaping (DutyOrbitSelection) -> Void) {
        ids = tracks.map(\.id)
        labels = Dictionary(tracks.map { ($0.id, $0.precisionLabel) }, uniquingKeysWith: { first, _ in first })
        self.publicCatalog = publicCatalog
        self.apply = apply
        _draft = State(initialValue: initial)
    }

    private func key(_ name: String) -> String { bookmarks.orbitKey(name, publicCatalog: publicCatalog) }
    private var items: Set<String> { computing ? draft.analysis : draft.display }
    private func choose(_ next: Set<String>) {
        if computing { draft.analysis = next } else { draft.show(next, ordered: ids) }
    }

    private var filtered: [String] {
        let choices = items
        return ids.filter { id in
            (query.isEmpty || id.localizedStandardContains(query))
            && filter.includes(id, selected: choices, favorite: bookmarks.contains(key(id)))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("选择范围", selection: $computing) {
                        Text("地图 · \(draft.display.count)").tag(false)
                        Text("计算 · \(draft.analysis.count)").tag(true)
                    }.pickerStyle(.segmented).accessibilityIdentifier("duty.fleet.scope")
                    if !computing {
                        Toggle("卫星名称", isOn: $draft.labels)
                        Toggle("显示轨道", isOn: $draft.trails)
                    }
                    Button(computing ? "采用地图选择" : "采用计算选择") {
                        choose(computing ? draft.display : draft.analysis)
                    }.disabled(computing ? draft.display.isEmpty : draft.analysis.isEmpty)
                } footer: {
                    Text(computing ? "用于成像分析与多星过境查询。可独立于地图选择。" : "点右侧准星切换跟踪对象，原有地面选点保留。")
                }
                Section {
                    HStack {
                        Picker("筛选", selection: $filter) {
                            ForEach(DutyOrbitSelection.Group.allCases) { Text($0.rawValue).tag($0) }
                        }.labelsHidden()
                        Spacer()
                        if bookmarks.enabled { groups }
                    }
                    commands
                    let list = filtered
                    if list.isEmpty { Text("没有匹配的卫星").foregroundStyle(.secondary) }
                    ForEach(list, id: \.self) { name in row(name) }
                }
            }
            .appList()
            .navigationTitle("卫星与轨道").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "卫星名称或 NORAD 编号")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") { apply(draft); dismiss() }
                        .disabled(!draft.valid).accessibilityIdentifier("duty.fleet.done")
                }
            }
            .onAppear { slots = bookmarks.groups(store) }
            .safeAreaInset(edge: .bottom) {
                if !draft.valid {
                    Text("地图和计算各需至少一颗卫星").font(.callout)
                        .padding().frame(maxWidth: .infinity).background(.regularMaterial)
                }
            }
            .alert("卫星组合", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("知道了") { message = nil }
            } message: { Text(message ?? "") }
            .alert("替换已有组合？", isPresented: Binding(get: { replace != nil }, set: { if !$0 { replace = nil } })) {
                Button("取消", role: .cancel) {}
                Button("替换", role: .destructive) { if let replace { save(replace) } }
            }
        }
    }

    private var commands: some View {
        HStack(spacing: 16) {
            Button("全选") { choose(items.union(filtered)) }
                .disabled(filtered.isEmpty).accessibilityIdentifier("duty.fleet.all")
            Button("反选") { choose(items.symmetricDifference(filtered)) }
            Button("仅当前") { choose([draft.focus]) }
                .disabled(draft.focus.isEmpty).accessibilityIdentifier("duty.fleet.only")
        }.buttonStyle(.borderless).font(.subheadline.weight(.medium)).frame(minHeight: 44)
    }

    private func row(_ name: String) -> some View {
        let chosen = items.contains(name)
        let tracking = draft.focus == name
        return HStack(spacing: 6) {
            Button {
                var next = items
                if !next.insert(name).inserted { next.remove(name) }
                choose(next)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle").font(.title3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("🛰️ " + name).foregroundStyle(.primary)
                        if let label = labels[name] { Text(label).font(.caption).foregroundStyle(.secondary) }
                    }.multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }
            .accessibilityValue(chosen ? "已选" : "未选").accessibilityIdentifier("duty.fleet.item")
            if !computing {
                Button { draft.track(name) } label: {
                    Image(systemName: tracking ? "scope" : "circle.dotted")
                        .foregroundStyle(tracking ? DS.Palette.accent : DS.Palette.textSecondary)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel((tracking ? "正在跟踪 " : "跟踪 ") + name)
            }
            DutyOrbitStar(id: key(name), name: name)
        }.buttonStyle(.borderless)
    }

    private var groups: some View {
        Menu {
            ForEach(1...5, id: \.self) { n in
                let slot = "组合 \(n)"
                if let saved = slots[slot] {
                    Menu(slot + " · \(saved.count) 颗") {
                        Button("载入") {
                            let index = Dictionary(ids.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
                            if !draft.restore(saved, index: index, ordered: ids, computing: computing) {
                                message = "当前星历缺少组合中的卫星，已保留原选择。"
                            }
                        }
                        Button("替换为当前选择") { replace = slot }.disabled(items.isEmpty)
                        Button("删除", role: .destructive) { write(slot, keys: nil) }
                    }
                } else {
                    Button("保存为" + slot) { save(slot) }.disabled(items.isEmpty)
                }
            }
        } label: { Label("组合", systemImage: "square.stack.3d.up").frame(minHeight: 44) }
    }

    private func save(_ slot: String) {
        let keys = Set(items.map { key($0) })
        guard keys.count == items.count else { message = "编号有重复，请核对目录。"; return }
        write(slot, keys: keys)
    }
    private func write(_ slot: String, keys: Set<String>?) {
        if bookmarks.writeGroup(slot: slot, keys: keys, store: store) {
            slots = bookmarks.groups(store)
        } else { message = "组合未保存，请核对当前账号及本机存储。" }
    }
}
