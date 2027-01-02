import Foundation

extension DutySTK {
    /// Optional provenance columns apply to one satellite and target pair. They
    /// never supply data to a propagation or tune the tolerance after a solve.
    enum InputKey: String, CaseIterable, Sendable, Identifiable {
        case samples = "SamplesSHA256", epoch = "EpochUTC", method = "Propagator"
        case time = "TimeScale", eop = "EarthOrientation", frame = "OutputFrame"
        case height = "Height(m)", latitude = "SiteLat(deg)", longitude = "SiteLon(deg)"
        case direction = "RollPositive", angle = "MinElevation(deg)"
        case left = "MaxLeft(deg)", right = "MaxRight(deg)", pitch = "MaxPitch(deg)"
        case sun = "MinSun(deg)", duration = "MinDuration(s)", settle = "Settle(s)"

        var id: Self { self }
        var title: String {
            switch self {
            case .samples: return "星历采样 SHA-256"
            case .epoch: return "历元 UTC"
            case .method: return "传播或插值方法"
            case .time: return "时标"
            case .eop: return "地球定向"
            case .frame: return "输出参考系"
            case .height: return "目标椭球高 m"
            case .latitude: return "目标纬度 °"
            case .longitude: return "目标经度 °"
            case .direction: return "报告侧摆正向"
            case .angle: return "最低仰角 °"
            case .left: return "左摆上限 °"
            case .right: return "右摆上限 °"
            case .pitch: return "俯仰上限 °"
            case .sun: return "最低太阳高度 °"
            case .duration: return "最短持续 s"
            case .settle: return "稳定时间 s"
            }
        }

        func normalized(_ text: String) -> String? {
            guard !text.isEmpty, text.utf8.count <= 384, text.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
            switch self {
            case .samples:
                guard text.utf8.count == 64, text.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else { return nil }
                return text.lowercased()
            case .epoch:
                var parser = Time()
                return parser.parse(text).map { DutySTK.stamp($0) }
            case .time:
                return ["UTC", "UTCG"].contains(text.uppercased()) ? "UTC" : nil
            case .frame:
                return ["FIXED", "ECEF", "地固"].contains(text.uppercased()) ? "Fixed" : nil
            case .direction:
                if ["RIGHT","右","右正"].contains(text.uppercased()) { return "Right" }
                if ["LEFT","左","左正"].contains(text.uppercased()) { return "Left" }
                return nil
            case .eop, .method:
                return text
            default:
                guard let number = Double(text), number.isFinite else { return nil }
                let range: ClosedRange<Double>
                switch self {
                case .height: range = -500...10000
                case .latitude, .sun: range = -90...90
                case .longitude: range = -180...180
                case .duration, .settle: range = 0...604800
                default: range = 0...90
                }
                return range.contains(number) ? String(number) : nil
            }
        }
    }

    struct InputPair: Sendable, Identifiable {
        enum State: String, Sendable { case unverified = "缺依据", matches = "相符", different = "有差异" }
        let id: InputKey
        let local: String?
        let reference: String?
        var state: State {
            guard let reference, let local else { return .unverified }
            let same: Bool
            switch id {
            case .method, .eop, .epoch, .samples, .direction, .time, .frame:
                same = local.caseInsensitiveCompare(reference) == .orderedSame
            default:
                guard let a = Double(local), let b = Double(reference) else { return .unverified }
                let delta = id == .longitude ? (a-b).remainder(dividingBy:360) : a-b
                same = abs(delta) <= 1e-9
            }
            return same ? .matches : .different
        }

        var description: String {
            id.title + " · " + state.rawValue + " · 本机 " + (local ?? "未知") + " · 参考 " + (reference ?? "未提供")
        }
    }

    struct WindowInstants: Sendable {
        let start: Date
        let peak: Date?
        let end: Date
    }
}

extension DutySTK.Report {
    func checks(track: DutyGlobe.Track?, samples: String?, site: DutyGlobe.Station?,
                minimum: Double?, leftPositive: Bool, imaging: DutyImaging.Report? = nil) -> [DutySTK.InputPair] {
        var local = [DutySTK.InputKey:String]()
        local[.samples] = samples
        local[.epoch] = track?.precision?.epoch.map(DutySTK.stamp)
        local[.method] = track?.precision?.method
        local[.eop] = track?.precision?.earthOrientation
        local[.time] = "UTC"
        local[.frame] = "Fixed"
        var reference = supplied
        // All supported report time columns are explicitly labelled UTC/UTCG.
        if columns.contains(where: { $0.uppercased().contains("UTC") }) { reference[.time] = "UTC" }
        var keys: [DutySTK.InputKey] = [.samples,.epoch,.method,.time,.frame,.eop]
        if needsSite {
            keys += [.latitude,.longitude,.height]
            if let point = site?.point {
                local[.latitude] = String(point.latitude)
                local[.longitude] = String(point.longitude)
                local[.height] = String(point.altitude * 1000)
            }
        }
        if hasRoll {
            keys.append(.direction)
            local[.direction] = leftPositive ? "Left" : "Right"
        }
        if windows, let limits = imaging?.limits {
            keys += [.left,.right,.pitch,.sun,.duration,.settle]
            local[.left] = String(limits.left)
            local[.right] = String(limits.right)
            local[.pitch] = String(limits.pitch)
            local[.sun] = String(limits.sun)
            local[.duration] = String(limits.duration)
            local[.settle] = String(limits.settle)
        } else if windows, let minimum {
            keys.append(.angle)
            local[.angle] = String(minimum)
        }
        for key in DutySTK.InputKey.allCases where reference[key] != nil && !keys.contains(key) { keys.append(key) }
        return keys.map { .init(id:$0,local:local[$0],reference:reference[$0]) }
    }
}

extension DutySTK.Difference {
    static let windowHeaders = ["参考峰值 UTC","本机峰值 UTC","参考终点 UTC","本机终点 UTC"]
    var windowColumns: [String] {
        [referenceWindow?.peak,localWindow?.peak,referenceWindow?.end,localWindow?.end].map {
            $0.map(DutySTK.stamp) ?? ""
        }
    }
}
