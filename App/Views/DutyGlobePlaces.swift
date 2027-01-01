import SwiftUI
import MapKit

/// Natural Earth label anchors and populated places. The TSV carries source versions and URLs.
/// Its stable order is coarse to fine, then countries/regions before settlements at each level.
struct DutyWorldPlace: Identifiable, Sendable {
    let id: Int
    let rank: Int
    let isCountry: Bool
    let point: DutyGlobe.Point
    let name: String
    let region: String
    let english: String
    private let aliases: String

    static let catalog: [DutyWorldPlace] = {
        guard let url = Bundle.main.url(forResource: "DutyWorldPlaces", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            guard line.first != "#" else { return nil }
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 9, let id = Int(fields[0]), let rank = Int(fields[1]), (0...6).contains(rank),
                  let lat = Double(fields[3]), (-90...90).contains(lat),
                  let lon = Double(fields[4]), (-180...180).contains(lon) else { return nil }
            return DutyWorldPlace(id: id, rank: rank, isCountry: fields[2] == "A",
                                  point: .init(latitude: lat, longitude: lon),
                                  name: String(fields[5]), region: String(fields[6]),
                                  english: String(fields[8]), aliases: String(fields[7]))
        }
    }()

    // Build the search index only on the first text query, never during globe rendering.
    private static let keys: [String] = catalog.map { place in
        let labels = [place.name, place.english] + place.aliases.split(separator: "|").map(String.init)
        return "|" + labels.map(normalize).joined(separator: "|") + "|"
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    static func search(_ query: String, limit: Int = 100) -> [DutyWorldPlace] {
        guard limit > 0 else { return [] }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return Array(catalog.prefix(limit)) }
        let simplified = query.applyingTransform(StringTransform(rawValue: "Traditional-Simplified"), reverse: false)
        let term = normalize(simplified ?? query)
        guard !term.isEmpty else { return [] }
        let prefix = "|" + term
        let exact = prefix + "|"
        var buckets = [[DutyWorldPlace]](repeating: [], count: 4)
        for (place, labels) in zip(catalog, keys) {
            let priority: Int
            if labels.contains(exact) { priority = 0 }
            else if labels.contains(prefix) { priority = 1 }
            else if labels.contains(term) { priority = 2 }
            else if term.hasSuffix("市"), term.dropLast() == place.name { priority = 2 }
            else if place.region.contains(term) { priority = 3 }
            else { continue }
            if buckets[priority].count < limit { buckets[priority].append(place) }
        }
        return Array(buckets.joined().prefix(limit))
    }
}

@MainActor
struct DutyGlobePlaces: View {
    let onPick: (DutyGlobe.Station) -> Void

    private struct OnlinePlace: Identifiable {
        let id: Int
        let name: String
        let address: String
        let point: DutyGlobe.Point
    }

    @Environment(\.dismiss) private var dismiss
    @FocusState private var typing: Bool
    @State private var query = ""
    @EnvironmentObject private var bookmarks: DutyOrbitBookmarks
    @State private var matches: [DutyWorldPlace] = []
    @State private var loading = true
    @State private var active: MKLocalSearch?
    @State private var online: [OnlinePlace] = []
    @State private var notice: String?

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("输入中英文地名", text: $query)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .focused($typing)
                        .submitLabel(.search)
                        .onSubmit { typing = false }
                        .accessibilityIdentifier("duty.places.query")
                    if !query.isEmpty {
                        Button {
                            query = ""
                            typing = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("清空搜索")
                    }
                }
                .padding(.leading, 12).frame(minHeight: 44)
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal).padding(.vertical, 6)
                List {
                    onlineSection
                    if term.isEmpty, bookmarks.hasPlaces {
                        Section("已收藏的地名") {
                            ForEach(DutyWorldPlace.catalog.filter { bookmarks.contains("place." + String($0.id)) }) { place in
                                placeRow(place)
                            }
                        }
                    }
                    Section {
                        if loading {
                            ProgressView("查询离线地名")
                        } else if matches.isEmpty {
                            Text("本机地名库中没有匹配项。试试其他名称或英文拼写。").foregroundStyle(.secondary)
                        } else {
                            ForEach(matches) { place in
                                if !term.isEmpty || !bookmarks.contains("place." + String(place.id)) { placeRow(place) }
                            }
                        }
                    } header: {
                        Text(term.isEmpty ? "常用地名 · 离线" : "本机搜索结果")
                    } footer: {
                        Text("离线地名来自 Natural Earth，最多显示 100 项。坐标为近似值，国家和地区采用地图标注点。")
                    }
                }
                .appList()
                .id(term)
            }
            .navigationTitle("查找地名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
            .task(id: term) { await filterLocal(term) }
            .onChange(of: query) { _ in resetOnline() }
            .onDisappear { resetOnline() }
        }
        .privacySensitive()
    }

    private func placeRow(_ place: DutyWorldPlace) -> some View {
        let region = place.isCountry ? "国家或地区" : place.region
        return HStack(spacing: 0) {
            row(place.name, detail: place.english + " · " + region, point: place.point,
                icon: place.isCountry ? "globe.asia.australia" : "building.2",
                id: "local.\(place.id)").buttonStyle(.borderless)
            DutyOrbitStar(id: "place." + String(place.id), name: place.name)
        }
    }

    private var onlineSection: some View {
        Section {
            Button(action: searchOnline) {
                HStack {
                    Label("用 Apple 地图联网搜索", systemImage: "map")
                    Spacer()
                    if active != nil { ProgressView() }
                }
                .frame(minHeight: 40)
            }
            .accessibilityIdentifier("duty.places.online")
            .disabled(term.isEmpty || active != nil)
            if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            ForEach(online) { item in
                row(item.name, detail: item.address, point: item.point, icon: "mappin.and.ellipse", id: "online.\(item.id)")
            }
        } footer: {
            Text("输入时仅查本机。点按联网搜索会把输入内容发送给 Apple 地图，请勿输入敏感信息。")
        }
    }

    private func row(_ name: String, detail: String, point: DutyGlobe.Point, icon: String, id: String) -> some View {
        Button {
            resetOnline()
            onPick(.init(name: name, point: point))
            dismiss()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: icon).frame(width: 22)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.body.weight(.medium)).foregroundStyle(.primary)
                    if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                    Text(point.orbitLabel).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "scope")
            }
            .padding(.vertical, 4).contentShape(Rectangle())
        }
        .accessibilityHint("选中并定位到此处")
        .accessibilityIdentifier("duty.places." + id)
    }

    private func filterLocal(_ input: String) async {
        loading = true
        if !input.isEmpty {
            do { try await Task.sleep(nanoseconds: 130_000_000) } catch { return }
        }
        let places = await Task.detached(priority: .userInitiated) { DutyWorldPlace.search(input) }.value
        guard !Task.isCancelled, input == term else { return }
        matches = places
        loading = false
    }

    private func resetOnline() {
        active?.cancel()
        active = nil
        online.removeAll()
        notice = nil
    }

    // Only this button handler may initiate a network search. No location manager or local data.
    private func searchOnline() {
        let submitted = term
        guard !submitted.isEmpty, active == nil else { return }
        typing = false
        resetOnline()
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = submitted
        let search = MKLocalSearch(request: request)
        active = search
        Task { @MainActor in
            guard active === search, submitted == term else { return }
            defer { if active === search { active = nil } }
            do {
                let response = try await search.start()
                guard active === search, submitted == term else { return }
                online = response.mapItems.enumerated().compactMap { index, item in
                    let coordinate = item.placemark.coordinate
                    guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
                    let name = item.name ?? submitted
                    let address = item.placemark.title ?? ""
                    return OnlinePlace(id: index, name: name, address: address == name ? "" : address,
                                       point: .init(latitude: coordinate.latitude, longitude: coordinate.longitude))
                }
                if online.isEmpty { notice = "Apple 地图未找到此地名。" }
            } catch {
                guard active === search, submitted == term else { return }
                notice = (error as? MKError)?.code == .placemarkNotFound
                    ? "Apple 地图未找到此地名。" : "联网搜索未完成，请检查网络或稍后重试。"
            }
        }
    }
}
