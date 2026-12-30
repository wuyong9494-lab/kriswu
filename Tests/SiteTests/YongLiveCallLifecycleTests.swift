import Foundation
import XCTest
@testable import ShiftReminder

@MainActor
private final class OfflineCallSocket: AILiveConnection {
    var writes: [String] = []
    var cuts: [String] = []
    var closeCount = 0
    private var incoming: [URLSessionWebSocketTask.Message] = []
    private var pending: CheckedContinuation<URLSessionWebSocketTask.Message, Error>?

    func emit(_ event: String) {
        if let pending {
            self.pending = nil
            pending.resume(returning: .string(event))
        } else {
            incoming.append(.string(event))
        }
    }

    func read() async throws -> URLSessionWebSocketTask.Message {
        if !incoming.isEmpty { return incoming.removeFirst() }
        return try await withCheckedThrowingContinuation { pending = $0 }
    }

    func write(_ data: Data) async throws {
        let event = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        writes.append(try XCTUnwrap(event?["type"] as? String))
        if writes.last == "conversation.item.truncate" {
            let item = try XCTUnwrap(event?["item_id"] as? String)
            let end = try XCTUnwrap(event?["audio_end_ms"] as? Int)
            cuts.append(item + ":" + String(end))
        }
    }

    func disconnect() {
        let reader = pending
        pending = nil
        reader?.resume(throwing: URLError(.networkConnectionLost))
    }

    func close() {
        closeCount += 1
        disconnect()
    }
}

@MainActor
private final class OfflineCallAudio: AILiveAudioIO {
    var activeOutputRouteDescription = "扬声器"
    var isReconfiguring = false
    var hasPendingPlayback = false
    var onPlaybackStarted: (@MainActor () -> Void)?
    var onPlaybackDrained: (@MainActor () -> Void)?
    var capture: (@Sendable (Data) -> Void)?
    var output = Data()
    var playbackLog: [Data] = []
    var playedMS = 0
    var stops = 0
    let routeOptions = [AILiveRouteOption(id: .bluetooth("device"), title: "测试耳机")]
    var selection: AILiveRouteOption.ID?
    func selectRoute(_ route: AILiveRouteOption.ID) throws {
        guard routeOptions.contains(where: { $0.id == route }) else { throw AILiveAudio.Issue.unavailable }
        selection = route
    }

    func start(onCapture: @escaping @Sendable (Data) -> Void) throws { capture = onCapture }
    func play(_ pcm16: Data) throws { output.append(pcm16); playbackLog.append(pcm16); onPlaybackStarted?() }
    func playedMilliseconds() -> Int { playedMS }
    func resetPlayback() { output.removeAll() }
    func ownsEngine(_ candidate: Any?) -> Bool { false }
    func reconfigureForRouteChange() async -> Bool {
        activeOutputRouteDescription = "蓝牙"
        return true
    }
    func stop() { capture = nil; stops += 1 }
}

@MainActor
final class YongLiveCallLifecycleTests: XCTestCase {
    private let ready = """
    {"type":"session.updated","session":{"audio":{
      "input":{"format":{"type":"audio/pcm","rate":24000},"turn_detection":{"type":"server_vad"}},
      "output":{"format":{"type":"audio/pcm","rate":24000}}}}}
    """

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        throw URLError(.timedOut)
    }

    func testBidirectionalCallGreetsOnceAndOnlyRedialsOnRequest() async throws {
        let audio = OfflineCallAudio()
        var sockets: [OfflineCallSocket] = []
        let call = AILiveCallController(audio: audio, permission: { true }) { _, _ in
            let socket = OfflineCallSocket()
            sockets.append(socket)
            return socket
        }
        call.setForeground(true)
        let model = try XCTUnwrap(AILiveProtocol.models.first)
        call.beginOwnAPI(model: model, apiKey: "fixture", customBaseURL: "https://voice.example/v1")
        defer { call.hangUp() }
        try await waitUntil { sockets.count == 1 }
        let socket = sockets[0]
        socket.emit(#"{"type":"session.created"}"#)
        try await waitUntil { socket.writes == ["session.update"] }
        XCTAssertNil(audio.capture)
        socket.emit(ready)
        socket.emit(ready)
        try await waitUntil { call.connected && socket.writes.contains("response.create") }
        audio.capture?(Data([1, 0]))
        socket.emit(#"{"type":"response.output_audio.delta","item_id":"item_1","content_index":0,"delta":"AgA="}"#)
        try await waitUntil { call.telemetry.audioSent && audio.output == Data([2, 0]) }
        call.toggleMute()
        audio.capture?(Data([3, 0]))
        XCTAssertEqual(call.routeOptions, audio.routeOptions)
        call.selectRoute(.bluetooth("disconnected"))
        XCTAssertNil(audio.selection)
        XCTAssertTrue(call.connected)
        call.selectRoute(.bluetooth("device"))
        try await waitUntil { call.telemetry.outputRoute == "蓝牙" }
        XCTAssertEqual(audio.selection, .bluetooth("device"))
        XCTAssertTrue(call.muted)
        call.handleAudioRouteRecovery()
        XCTAssertEqual(socket.writes.filter { $0 == "input_audio_buffer.append" }.count, 1)
        XCTAssertEqual(socket.writes.filter { $0 == "response.create" }.count, 1)
        socket.disconnect()
        try await waitUntil { call.callPhase == .disconnected }
        XCTAssertFalse(call.active)
        XCTAssertTrue(call.routeOptions.isEmpty)
        XCTAssertFalse(call.muted)
        XCTAssertNil(audio.capture)
        XCTAssertNil(audio.onPlaybackStarted)
        XCTAssertEqual(audio.stops, 1)
        XCTAssertEqual(socket.closeCount, 1)
        XCTAssertEqual(sockets.count, 1)

        call.beginOwnAPI(model: model, apiKey: "fixture", customBaseURL: "https://voice.example/v1")
        try await waitUntil { sockets.count == 2 }
        sockets[1].emit(#"{"type":"session.created"}"#)
        sockets[1].emit(ready)
        sockets[1].emit(#"{"type":"response.output_audio_transcript.delta","delta":"私有记录"}"#)
        try await waitUntil { call.liveTranscript == "私有记录" }
        call.onTranscriptReadyToSave = { _ in XCTFail("An account switch must discard the old transcript") }
        call.discardForContextChange()
        call.hangUp()
        XCTAssertTrue(call.liveTranscript.isEmpty)
        XCTAssertTrue(call.fullTranscriptEntries.isEmpty)
        XCTAssertNil(call.onTranscriptReadyToSave)
        XCTAssertEqual(audio.stops, 2)
        XCTAssertEqual(sockets[1].closeCount, 1)
    }

    func testThreeInterruptionsTruncatePlayedAudioAndDropLatePackets() async throws {
        let audio = OfflineCallAudio()
        let socket = OfflineCallSocket()
        let call = AILiveCallController(audio: audio, permission: { true }) { _, _ in socket }
        call.setForeground(true)
        call.beginOwnAPI(model: try XCTUnwrap(AILiveProtocol.models.first), apiKey: "fixture", customBaseURL: "https://voice.example/v1")
        defer { call.hangUp() }
        socket.emit(#"{"type":"session.created"}"#)
        socket.emit(ready)
        try await waitUntil { call.connected && socket.writes.contains("response.create") }
        let frame = Data(repeating: 1, count: 4_800) // 100 ms of mono PCM16 at 24 kHz.
        func response(_ id: Int, _ data: Data) -> String {
            #"{"type":"response.output_audio.delta","item_id":"item_\#(id)","content_index":0,"delta":"\#(data.base64EncodedString())"}"#
        }
        socket.emit(response(0, frame))
        try await waitUntil { audio.output == frame }
        for turn in 1...3 {
            audio.playedMS = turn * 10
            audio.capture?(Data([UInt8(turn), 0]))
            socket.emit(#"{"type":"input_audio_buffer.speech_started"}"#)
            try await waitUntil { socket.cuts.count == turn && audio.output.isEmpty }
            XCTAssertEqual(socket.cuts.last, "item_\(turn - 1):\(turn * 10)")
            socket.emit(#"{"type":"input_audio_buffer.speech_stopped"}"#)
            socket.emit(response(turn - 1, Data([9, 0])))
            socket.emit(response(turn, frame))
            try await waitUntil {
                audio.output == frame && socket.writes.filter { $0 == "input_audio_buffer.append" }.count == turn
            }
            XCTAssertEqual(audio.playbackLog.count, turn + 1)
            XCTAssertEqual(call.callPhase, .speaking)
        }
        XCTAssertEqual(socket.writes.filter { $0 == "response.create" }.count, 1)
        XCTAssertTrue(call.telemetry.serverVADStopped)
        call.hangUp()
        XCTAssertNil(audio.capture)
        XCTAssertNil(audio.onPlaybackDrained)
        XCTAssertEqual(socket.closeCount, 1)
    }

    func testSilentReplyAfterVADStopsReleasesMicrophoneAndNeverAutoRedials() async throws {
        let audio = OfflineCallAudio()
        let socket = OfflineCallSocket()
        var opened = 0
        let call = AILiveCallController(audio: audio, permission: { true }, replyTimeout: 120_000_000) { _, _ in
            opened += 1
            return socket
        }
        call.setForeground(true)
        call.beginOwnAPI(model: try XCTUnwrap(AILiveProtocol.models.first), apiKey: "fixture", customBaseURL: "https://voice.example/v1")
        defer { call.hangUp() }
        socket.emit(#"{"type":"session.created"}"#)
        socket.emit(ready)
        socket.emit(#"{"type":"response.output_audio.delta","item_id":"greeting","content_index":0,"delta":"AgA="}"#)
        try await waitUntil { call.connected && audio.output == Data([2, 0]) }
        audio.capture?(Data([1, 0]))
        socket.emit(#"{"type":"input_audio_buffer.speech_started"}"#)
        socket.emit(#"{"type":"input_audio_buffer.speech_stopped"}"#)
        try await waitUntil { call.callPhase == .disconnected }
        XCTAssertTrue(call.telemetry.serverVADStopped)
        XCTAssertTrue(call.status.contains("超时"))
        XCTAssertFalse(call.active)
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(socket.closeCount, 1)
        XCTAssertNil(audio.capture)
        XCTAssertEqual(audio.stops, 1)
    }

    func testDeniedMicrophoneNeverOpensSocket() async throws {
        let call = AILiveCallController(audio: OfflineCallAudio(), permission: { false }) { _, _ in
            XCTFail("No socket before microphone permission")
            return OfflineCallSocket()
        }
        call.setForeground(true)
        call.beginOwnAPI(model: try XCTUnwrap(AILiveProtocol.models.first), apiKey: "fixture", customBaseURL: "https://voice.example/v1")
        try await waitUntil { call.callPhase == .disconnected }
        XCTAssertTrue(call.needsMicrophoneSettings)
        XCTAssertFalse(call.active)
    }
}
