import Foundation

extension DutyPrecision {
    enum Solver: String, Sendable, CaseIterable {
        case dormandPrince = "Dormand–Prince 5(4)"
        case fehlberg = "Fehlberg 8(7)"
        var exponent: Double { self == .fehlberg ? -0.125 : -0.2 }
    }

    /// The two tests are applied independently to the (km, km/s) phase.
    /// Neither tolerance describes orbit prediction or observed pointing error.
    enum LocalTolerance: String, Sendable, CaseIterable {
        case standard = "标准"
        case tight = "严格"
        var position: Double { self == .standard ? 1e-9 : 1e-10 }
        var velocity: Double { position / 1000 }
        var label: String { self == .standard ? "10⁻⁹ km · 10⁻¹² km/s" : "10⁻¹⁰ km · 10⁻¹³ km/s" }
    }

    /// Fehlberg, NASA TR R-287, RKF 7(8), sparse 13-stage tableau. Indices
    /// below follow the paper's numbering from 1. Advance using order eight.
    private struct Term: Sendable {
        let k: Int
        let weight: Double
        init(_ index: Int, _ numerator: Int, _ denominator: Int = 1) {
            k = index
            weight = Double(numerator) / Double(denominator)
        }
    }
    private static let abscissa: [Double] = [
        0, 2.0/27, 1.0/9, 1.0/6, 5.0/12, 0.5, 5.0/6, 1.0/6, 2.0/3, 1.0/3, 1, 0, 1
    ]
    private static let tableau: [[Term]] = [
        [],
        [.init(1,2,27)],
        [.init(1,1,36), .init(2,1,12)],
        [.init(1,1,24), .init(3,1,8)],
        [.init(1,5,12), .init(3,-25,16), .init(4,25,16)],
        [.init(1,1,20), .init(4,1,4), .init(5,1,5)],
        [.init(1,-25,108), .init(4,125,108), .init(5,-65,27), .init(6,125,54)],
        [.init(1,31,300), .init(5,61,225), .init(6,-2,9), .init(7,13,900)],
        [.init(1,2), .init(4,-53,6), .init(5,704,45), .init(6,-107,9), .init(7,67,90), .init(8,3)],
        [.init(1,-91,108), .init(4,23,108), .init(5,-976,135), .init(6,311,54),
         .init(7,-19,60), .init(8,17,6), .init(9,-1,12)],
        [.init(1,2383,4100), .init(4,-341,164), .init(5,4496,1025), .init(6,-301,82), .init(7,2133,4100),
         .init(8,45,82), .init(9,45,164), .init(10,18,41)],
        [.init(1,3,205), .init(6,-6,41), .init(7,-3,205), .init(8,-3,41), .init(9,3,41), .init(10,6,41)],
        [.init(1,-1777,4100), .init(4,-341,164), .init(5,4496,1025), .init(6,-289,82), .init(7,2193,4100),
         .init(8,51,82), .init(9,33,164), .init(10,12,41), .init(12,1)]
    ]

    static func fehlbergStep(_ current: SIMD8<Double>, at t: Double, step: Double,
                             rate: (Double, SIMD8<Double>) throws -> SIMD8<Double>) rethrows
        -> (SIMD8<Double>, SIMD8<Double>) {
        var k = [SIMD8<Double>](repeating: .zero, count: 14)
        for i in tableau.indices {
            var delta = SIMD8<Double>.zero
            for term in tableau[i] { delta += k[term.k] * term.weight }
            k[i+1] = try rate(t + step * abscissa[i], current + delta) * step
        }
        var update = k[6] * (34.0 / 105)
        update += (k[7] + k[8]) * (9.0 / 35)
        update += (k[9] + k[10]) * (9.0 / 280)
        update += (k[12] + k[13]) * (41.0 / 840)
        let difference = (k[12] - k[1]) + (k[13] - k[11])
        return (current + update, difference * (41.0 / 840))
    }
}
