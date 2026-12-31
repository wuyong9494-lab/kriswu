import SwiftUI
import MapKit

/// Use a dedicated device-only Keychain namespace. Only random IDs enter the rules database.
enum DutyStationPinStore {
    private static func key(_ id: UUID) -> String { "duty.station.position." + id.uuidString }

    static func read(_ id: UUID) -> DutyStationPosition? {
        guard let raw = Keychain.connectorToken(for: key(id)),
              let value = try? JSONDecoder().decode(DutyStationPosition.self, from: Data(raw.utf8)),
              value.isValid else { return nil }
        return value
    }

    static func write(_ position: DutyStationPosition, id: UUID) -> Bool {
        guard position.isValid, let data = try? JSONEncoder().encode(position),
              let string = String(data: data, encoding: .utf8) else { return false }
        return Keychain.setConnectorToken(string, for: key(id))
    }

    static func discard(_ old: [PassPlan.OperatorRule], keeping remaining: [PassPlan.OperatorRule]) {
        let obsolete = Set(old.compactMap(\.localMapReference)).subtracting(remaining.compactMap(\.localMapReference))
        for id in obsolete { Keychain.setConnectorToken("", for: key(id)) }
    }
}

struct DutyStationOverview: View {
    @EnvironmentObject private var store: AppStore
    @State private var rows: [Station] = []
    @State private var query = ""
    @State private var editing: Station?
    @State private var mapEnabled = false
    @State private var selected: Int?
    @State private var region = MKCoordinateRegion(
        center: .init(latitude: 35, longitude: 105), span: .init(latitudeDelta: 48, longitudeDelta: 65)
    )

    private struct Station: Identifiable {
        let id: Int
        let rule: PassPlan.OperatorRule
        let position: DutyStationPosition?
    }

    private struct Pin: Identifiable {
        let station: Station
        let coordinate: CLLocationCoordinate2D
        var id: Int { station.id }

        init?(_ station: Station) {
            guard let position = station.position else { return nil }
            self.station = station
            self.coordinate = position.coordinate
        }
    }

    private var filtered: [Station] {
        guard !query.isEmpty else { return rows }
        return rows.filter { row in
            let values = [row.rule.name] + row.rule.prefixes + (row.rule.exactStations ?? [])
            return values.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        let results = filtered
        let pins = results.compactMap(Pin.init)
        List {
            if !pins.isEmpty {
                Section {
                    if mapEnabled {
                        Map(coordinateRegion: $region, interactionModes: [.zoom, .pan], showsUserLocation: false,
                            annotationItems: pins) { pin in
                            MapAnnotation(coordinate: pin.coordinate) {
                                Button { focus(pin.station) } label: {
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.title)
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, selected == pin.id ? Color.orange : Color.accentColor)
                                        .frame(width: 44, height: 44)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(pin.station.rule.name)
                            }
                        }
                        .frame(height: 240)
                        .listRowInsets(EdgeInsets())
                        if let target = pins.first(where: { $0.id == selected }) {
                            Button(target.station.rule.name) { editing = target.station }
                        }
                        Button("收起地图") { mapEnabled = false }
                    } else {
                        Button {
                            guard let pin = pins.first else { return }
                            focus(pin.station)
                            mapEnabled = true
                        } label: {
                            Label("显示地图", systemImage: "map")
                        }
                    }
                } footer: {
                    Text("显示地图会向 Apple 地图请求所看区域的底图，不获取你的位置。")
                }
            }
            Section {
                if results.isEmpty {
                    Text("没有匹配的站点").foregroundStyle(.secondary)
                }
                ForEach(results) { row in
                    HStack {
                        Button {
                            if mapEnabled && row.position != nil { focus(row) } else { editing = row }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.rule.name).foregroundStyle(.primary)
                                if let position = row.position {
                                    Text("\(position.latitude, specifier: "%.4f")° · \(position.longitude, specifier: "%.4f")°")
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        .privacySensitive()
                                } else {
                                    Text(row.rule.localMapReference == nil ? "添加位置" : "本机缺少坐标，点按重新设置")
                                        .font(.subheadline)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        if row.position != nil {
                            Button { editing = row } label: {
                                Image(systemName: "pencil").frame(width: 44, height: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("编辑\(row.rule.name)位置")
                        }
                    }
                }
            } header: {
                Text("已标记 \(pins.count) / \(results.count)")
            } footer: {
                Text("每条规则可手动标记一个参考位置。坐标只保存在本机钥匙串，不随对照表导出。")
            }
        }
        .appList()
        .navigationTitle("地面站位置")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "名称、前缀或完整站名")
        .onAppear { reload() }
        .onChange(of: store.settings.passPlanOperators) { _ in reload() }
        .onChange(of: query) { _ in
            if mapEnabled, let first = filtered.first(where: { $0.position != nil }) { focus(first) }
        }
        .sheet(item: $editing, onDismiss: reload) { row in
            PositionEditor(station: row)
        }
    }

    private func reload() {
        rows = store.settings.passPlanOperators.enumerated().map { index, rule in
            Station(id: index, rule: rule, position: rule.localMapReference.flatMap(DutyStationPinStore.read))
        }
        if mapEnabled, let first = filtered.first(where: { $0.position != nil }) {
            focus(filtered.first(where: { $0.id == selected && $0.position != nil }) ?? first)
        }
    }

    private func focus(_ row: Station) {
        guard let position = row.position else { return }
        selected = row.id
        region = .init(center: position.coordinate, span: .init(latitudeDelta: 18, longitudeDelta: 22))
    }

    private struct PositionEditor: View {
        @Environment(\.dismiss) private var dismiss
        @EnvironmentObject private var store: AppStore
        private enum Field { case latitude, longitude }
        @FocusState private var field: Field?
        @State private var latitude: String
        @State private var longitude: String
        @State private var error: String?
        @State private var deleting = false
        let station: Station

        init(station: Station) {
            self.station = station
            _latitude = State(initialValue: station.position.map { String($0.latitude) } ?? "")
            _longitude = State(initialValue: station.position.map { String($0.longitude) } ?? "")
        }

        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        TextField("纬度（−90 至 90）", text: $latitude)
                            .focused($field, equals: .latitude)
                            .submitLabel(.next).onSubmit { field = .longitude }
                            .accessibilityIdentifier("station.position.latitude")
                        TextField("经度（−180 至 180）", text: $longitude)
                            .focused($field, equals: .longitude)
                            .submitLabel(.done).onSubmit { field = nil }
                            .accessibilityIdentifier("station.position.longitude")
                    } header: {
                        Text(station.rule.name)
                    } footer: {
                        Text("输入十进制度数，南纬和西经使用负数。仅填写允许保存在当前设备上的信息。")
                    }
                    .keyboardType(.numbersAndPunctuation)
                    if let error { Text(error).foregroundStyle(DS.Palette.danger) }
                    if station.rule.localMapReference != nil {
                        Button("移除位置", role: .destructive) { deleting = true }
                            .confirmationDialog("保留规则并删除本机坐标？", isPresented: $deleting, titleVisibility: .visible) {
                                Button("移除位置", role: .destructive) { save(remove: true) }
                            }
                    }
                }
                .appList()
                .navigationTitle("编辑位置")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { field = nil; save(remove: false) }.accessibilityIdentifier("station.position.save")
                    }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("收起键盘") { field = nil }
                    }
                }
            }
        }

        private func save(remove: Bool) {
            let rules = store.settings.passPlanOperators
            guard rules.indices.contains(station.id), rules[station.id] == station.rule else {
                error = "规则已变更，请返回列表重新选择。"
                return
            }
            var reference: UUID?
            if !remove {
                guard let value = DutyStationPosition.parse(latitude: latitude, longitude: longitude) else {
                    error = "请填写有效的纬度和经度。"
                    return
                }
                let newID = UUID()
                guard DutyStationPinStore.write(value, id: newID) else {
                    error = "未能写入钥匙串，请解锁设备后重试。"
                    return
                }
                reference = newID
            }
            store.settings.passPlanOperators[station.id].localMapReference = reference
            store.flushSave(wait: true)
            DutyStationPinStore.discard([station.rule], keeping: store.settings.passPlanOperators)
            dismiss()
        }
    }
}

private extension DutyStationPosition {
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}
