import Foundation

/// Device-local turn anchors. No conversation titles, text, temporary transcripts, or credentials.
struct WuMindReadingPositions: Codable, Equatable {
    private struct Position: Codable, Equatable {
        let conversation: UUID
        let turn: UUID
    }

    private var positions: [Position] = []

    func anchor(for conversation: UUID) -> UUID? {
        positions.first { $0.conversation == conversation }?.turn
    }

    mutating func record(_ turn: UUID?, for conversation: UUID) {
        positions.removeAll { $0.conversation == conversation }
        guard let turn else { return }
        positions.insert(Position(conversation: conversation, turn: turn), at: 0)
        if positions.count > 128 { positions.removeLast(positions.count - 128) }
    }
}
