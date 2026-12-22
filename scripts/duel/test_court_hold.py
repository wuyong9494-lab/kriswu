#!/usr/bin/env python3
"""Exercise production Unity hold routing without UIKit or any physical pads."""
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
view = (ROOT / "App/Views/DuelView.swift").read_text()


def section(text, start, end):
    begin = text.index(start)
    return text[begin:text.index(end, begin)]


def harness():
    core = ROOT / "Sources/ShiftCore"
    bridge = (ROOT / "App/Services/DuelUnityBridge.swift").read_text()
    peripheral = (ROOT / "App/Services/DuelPeripheralInput.swift").read_text()
    action = section((core / "DuelWeaponInput.swift").read_text(), "public enum Action:", "\n")
    # Non-Unity fallback and actual output transports are doubles. Input union,
    # button edges, timers, cancellation, role routing and wire format are live.
    return "\n".join([
        "import Foundation", "public struct DuelWeaponInput {", action,
        """func setGuardHeld(_ b: Bool) {}
        func cancel(action: Action) {}
        func action(_ a: Action, down: Bool) {}
        func cancelPendingMotion(x: Int, y: Int) {}
        func direction(x: Int, y: Int) {}
        func cancelAll() {}
        }""",
        (core / "DuelPhysicalInput.swift").read_text(),
        "enum DuelPeripheralInput {",
        section(peripheral, "struct ExtendedGamepadExtras:", "private var extrasBySource"), "}",
        section(bridge, "struct DuelUnityInputPayload:", "/// Live HUD state"),
        """
        @MainActor final class DuelUnityRuntime {
            static let shared = DuelUnityRuntime()
            var frames = [[DuelUnityInputPayload](), [DuelUnityInputPayload]()]
            func pushInput(_ p: DuelUnityInputPayload) { frames[0].append(p) }
            func pushP2Input(_ p: DuelUnityInputPayload) { frames[1].append(p) }
        }
        @MainActor final class DuelRemoteOnlineService {
            static let shared = DuelRemoteOnlineService()
            var wire = [String]()
            func sendInputWire(_ s: String) { wire.append(s) }
        }
        struct Game { func cancelBufferedInputs() {} }
        @MainActor final class Session {
            enum Mode { case offline, remote }
            var driver = Mode.offline
            var game = Game(), weaponInput = DuelWeaponInput(), physicalInput = DuelPhysicalInput()
            var setup = (p2ControlMode: 1, localPlayerSeat: 0)
            var usesUnityRenderer = true, acceptsPhysicalInput = true
            var held = Set<String>(), taps = [String](), pendingContextualThrowCommand: Int?
            var pendingPhase2Ultimate = false, resettingPhysicalInput = false
            var inputReset: (() -> Void)?
        """,
        section(view, "private var unityWeaponHolds:", "\n"),
        section(view, "private var p2PhysicalInput =", "init(_ setup:"),
        section(view, "func updatePhysicalInput(", "func pause()"), "}", TESTS
    ])


TESTS = r"""
@main struct Test {
    @MainActor static func main() async {
        let s = Session(), r = DuelUnityRuntime.shared, remote = DuelRemoteOnlineService.shared
        let hold = DuelPhysicalInput.State(actions: [.weapon])
        @MainActor func send(_ seat: Int, _ state: DuelPhysicalInput.State, cancel: Bool = false) {
            s.updatePhysicalInput(state, source: "pad\(seat)", cancelled: cancel,
                                  extras: .init(seatIndex: seat, isGamepadDevice: true))
        }
        @MainActor func expect(_ a: Int, _ b: Int) async {
            try! await Task.sleep(nanoseconds: 240_000_000)
            let totals = r.frames.map { $0.filter { $0.heavy }.count }
            precondition(totals == [a,b], "got \(totals), expected \([a,b])")
            for packet in r.frames.flatMap({$0}) where packet.heavy {
                precondition(packet.weaponHeld && !packet.weapon && packet.moveX == 0 && packet.vertical == 0)
            }
            s.clearInput()
            r.frames = [[],[]]
        }
        send(0,hold); send(1,hold); send(1,hold)
        precondition(r.frames.allSatisfy { $0.filter { $0.weapon }.count == 1 && !$0.contains { $0.heavy } })
        await expect(1,1)
        send(0,hold); send(1,hold); send(1,.neutral)
        await expect(1,0)
        send(0,hold); send(1,hold); s.cancelWeaponInput()
        await expect(0,1)
        send(0,hold); send(1,hold)
        send(0,.init(x: 1, actions: [.weapon])); send(1,.init(y: -1, actions: [.weapon]))
        send(0,hold); send(1,hold)
        await expect(0,0)
        send(0,hold); send(1,hold); send(1,.neutral,cancel: true); send(0,.neutral,cancel: true)
        await expect(0,0)
        send(0,hold); send(1,hold); s.clearInput()
        precondition(r.frames.allSatisfy { $0.last?.compactWireString == "0,0,0" })
        await expect(0,0)
        send(0,hold); send(1,hold); s.acceptsPhysicalInput = false
        await expect(0,0)
        s.acceptsPhysicalInput = true
        precondition(remote.wire.isEmpty)
        for seat in 0...1 {
            s.setup = (2,seat)
            send(0,hold)
            await expect(1-seat,seat)
            precondition(remote.wire == ["0,0,3","0,0,6"])
            remote.wire.removeAll()
        }
        print("PASS 9 local and network hold scenarios")
    }
}
"""

if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "Hold.swift"
        path.write_text(harness())
        binary = Path(tmp) / "hold"
        subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-parse-as-library", str(path),
                        "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)
