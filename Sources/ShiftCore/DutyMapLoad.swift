/// Presentation state only. MapKit can keep requesting labels, relief and finer
/// tiles long after the map is usable. No event here certifies imagery coverage.
struct DutyMapLoad: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case starting, waiting, quiet, interrupted
    }

    enum Event: Sendable {
        case showProgress, deadline, partialFrame, rendered, loaded, requestFailed
    }

    private(set) var phase = Phase.starting
    private(set) var generation = 0

    /// Start a new presentation only for an explicit change of base layer,
    /// elevation mode or map instance. Panning and auto-follow are incremental.
    mutating func restart() {
        generation &+= 1
        phase = .starting
    }

    mutating func receive(_ event: Event, for session: Int) {
        guard session == generation else { return }
        switch event {
        case .showProgress:
            if phase == .starting { phase = .waiting }
        case .deadline:
            // An elapsed timer is not a network error.
            if phase == .waiting || phase == .starting { phase = .quiet }
        case .partialFrame:
            // Cached tiles can draw even when offline. They retire the spinner,
            // but cannot resolve a separately reported request error.
            if phase != .interrupted { phase = .quiet }
        case .rendered, .loaded:
            phase = .quiet
        case .requestFailed:
            // Only the layer picker indicates an interrupted request. A later
            // successful load or complete draw clears it.
            phase = .interrupted
        }
    }
}
