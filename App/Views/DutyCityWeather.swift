import SwiftUI

/// No location requests, account identifiers, roster contents or free-text input.
private struct DutyWeatherCity: Identifiable, Hashable {
    let id: String
    let latitude: Double
    let longitude: Double

    init(_ city: String, _ latitude: Double, _ longitude: Double) {
        self.id = city
        self.latitude = latitude
        self.longitude = longitude
    }

    static let options: [Self] = [
        .init("长春", 43.89, 125.32), .init("吉林", 43.84, 126.55), .init("哈尔滨", 45.75, 126.63),
        .init("沈阳", 41.80, 123.43), .init("大连", 38.91, 121.61), .init("北京", 39.90, 116.41),
        .init("天津", 39.13, 117.20), .init("上海", 31.23, 121.47), .init("广州", 23.13, 113.26),
        .init("深圳", 22.54, 114.06), .init("杭州", 30.27, 120.15), .init("南京", 32.06, 118.80),
        .init("武汉", 30.59, 114.31), .init("长沙", 28.23, 112.94), .init("西安", 34.34, 108.94),
        .init("成都", 30.57, 104.07), .init("重庆", 29.56, 106.55), .init("厦门", 24.48, 118.09),
        .init("海口", 20.04, 110.20), .init("三亚", 18.25, 109.51), .init("昆明", 25.04, 102.71),
        .init("青岛", 36.07, 120.38), .init("济南", 36.65, 117.12), .init("郑州", 34.75, 113.62),
        .init("呼和浩特", 40.84, 111.75), .init("兰州", 36.06, 103.83), .init("乌鲁木齐", 43.83, 87.62),
        .init("拉萨", 29.65, 91.14), .init("酒泉", 39.73, 98.49), .init("太原", 37.87, 112.55)
    ]

    static func city(_ name: String) -> Self? { options.first { $0.id == name } }

    func load() async throws -> DutyCityConditions {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.open-meteo.com"
        components.path = "/v1/forecast"
        components.queryItems = [
            .init(name: "latitude", value: String(latitude)), .init(name: "longitude", value: String(longitude)),
            .init(name: "current", value: "temperature_2m,weather_code"), .init(name: "timeformat", value: "unixtime")
        ]
        guard let url = components.url else { throw URLError(.badURL) }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 9
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == url, http.expectedContentLength <= 16_384 else { throw URLError(.badServerResponse) }
        var bytes = Data()
        for try await byte in stream {
            guard bytes.count < 16_384 else { throw URLError(.dataLengthExceedsMaximum) }
            bytes.append(byte)
        }
        let result = try JSONDecoder().decode(DutyCityConditions.self, from: bytes)
        guard result.usable(at: Date()) else { throw URLError(.cannotParseResponse) }
        return result
    }
}

/// Keep one observation in memory across navigation and lazy-list recycling.
@MainActor
private enum DutyWeatherCache {
    private static var last: (city: String, bucket: Int, value: DutyCityConditions)?

    static func read(city: String, bucket: Int, now: Date) -> DutyCityConditions? {
        guard let last, last.city == city, last.bucket == bucket, last.value.usable(at: now) else { return nil }
        return last.value
    }

    static func save(_ value: DutyCityConditions, city: String, bucket: Int) {
        last = (city, bucket, value)
    }

    static func clear() { last = nil }
}

struct DutyCityWeather: View {
    @AppStorage("duty.weather.city.v1") private var chosen = ""
    @State private var editing = false
    @State private var snapshot: DutyCityConditions?
    @State private var loadedFor = ""
    @State private var query = ""
    @State private var failed = false
    @State private var refresh = 0
    let now: Date
    private var city: DutyWeatherCity? { DutyWeatherCity.city(chosen) }

    var body: some View {
        let bucket = Int(now.timeIntervalSince1970 / 1800)
        Button {
            query = ""
            editing = true
        } label: {
            if let city {
                if let snapshot, loadedFor == chosen, snapshot.usable(at: now) {
                    let temperature = Int(snapshot.current.temperature_2m.rounded())
                    Label("\(city.id) \(temperature)°", systemImage: snapshot.summary.icon)
                        .accessibilityLabel("\(city.id)，\(snapshot.summary.label)，\(temperature)摄氏度")
                } else if failed {
                    Label("天气未更新", systemImage: "cloud")
                } else {
                    ProgressView().accessibilityLabel("正在更新天气")
                }
            } else {
                Label("天气", systemImage: "cloud.sun")
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(DS.Palette.textSecondary)
        .padding(.horizontal, 10)
        .frame(minWidth: 44, minHeight: 44)
        .background(DS.Palette.surfaceSunken, in: Capsule())
        .contentShape(Capsule())
        .accessibilityIdentifier("today.weather")
        .task(id: "\(chosen)|\(bucket)|\(refresh)") { @MainActor in
            guard let city, !AppStore.isDemo else { failed = true; return }
            failed = false
            if let cached = DutyWeatherCache.read(city: city.id, bucket: bucket, now: now) {
                loadedFor = city.id
                snapshot = cached
                return
            }
            do {
                let value = try await city.load()
                guard !Task.isCancelled, chosen == city.id else { return }
                DutyWeatherCache.save(value, city: city.id, bucket: bucket)
                loadedFor = city.id
                snapshot = value
            } catch {
                if !Task.isCancelled, chosen == city.id { failed = true }
            }
        }
        .sheet(isPresented: $editing) { settings }
    }

    private var settings: some View {
        NavigationStack {
            List {
                Section {
                    if let city {
                        LabeledContent("当前城市", value: city.id)
                        if let snapshot, loadedFor == chosen, snapshot.usable(at: now) {
                            let date = Date(timeIntervalSince1970: TimeInterval(snapshot.current.time))
                            LabeledContent(snapshot.summary.label, value: date.formatted(date: .omitted, time: .shortened) + " 更新")
                        }
                        if failed {
                            Button("天气更新失败，点按重试") { refresh += 1 }
                        }
                        Button("关闭天气") {
                            chosen = ""
                            DutyWeatherCache.clear()
                            snapshot = nil
                            editing = false
                        }
                    }
                    Text("选择城市即允许首页通过 Open-Meteo 查询天气。只发送市中心经纬度，不申请定位，不发送账号与排班。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let source = URL(string: "https://open-meteo.com/") {
                        Link("天气数据来自 Open-Meteo", destination: source).font(.footnote)
                    }
                }
                Section("选择城市") {
                    ForEach(DutyWeatherCity.options.filter { query.isEmpty || $0.id.contains(query) }) { city in
                        Button {
                            chosen = city.id
                            editing = false
                        } label: {
                            HStack {
                                Text(city.id)
                                Spacer()
                                if chosen == city.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "搜索城市")
            .navigationTitle("城市天气")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { editing = false } }
            }
        }
    }
}
