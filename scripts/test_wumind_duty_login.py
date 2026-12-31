"""Verify the Swift role check and the Testing login exchange entirely offline."""
from hashlib import sha256
from pathlib import Path
import re
import secrets
import subprocess
import sys
import tempfile
import unittest


class DutyLogin(unittest.TestCase):
    def test_swift_duty_login(self):
        root = Path(__file__).resolve().parents[1]
        salt = secrets.token_hex(12)
        admin = secrets.token_hex(11)
        manager = secrets.token_hex(12)

        def fixture(value):
            digest = sha256((salt + value).encode()).digest()
            for _ in range(99999):
                digest = sha256(digest + salt.encode()).digest()
            return digest.hex()

        roles = (root / "App/Services/Roles.swift").read_text()
        for name, value in [("salt", salt), ("adminHash", fixture(admin)), ("managerHash", fixture(manager))]:
            roles, count = re.subn(rf'private static let {name} = "[^"]+"',
                                   f'private static let {name} = "{value}"', roles)
            self.assertEqual(count, 1)

        service = (root / "App/Services/DutyHoursService.swift").read_text()
        exchange = service.split("@MainActor\nfinal class DutyHoursPasswordSession {", 1)[1].split("\n#endif", 1)[0]
        source = roles + (root / "Sources/ShiftCore/DutyHoursAdminAccess.swift").read_text() + """
enum HoursError: Error { case permission, server }
enum DutyHoursConnection { struct Problem: Error { let errorDescription: String } }
@MainActor
final class DutyHoursPasswordSession {
""" + exchange + """
@main
struct Test {
    @MainActor static func main() async throws {
        let denied = await RoleAuth.authenticate("wrong", as: .admin)
        let manager = await RoleAuth.authenticate("MANAGER_SAMPLE", as: .manager)
        precondition(denied == nil && manager != nil && manager?.hoursCredential == nil)
        let login = await RoleAuth.authenticate(" ADMIN_SAMPLE ", as: .admin)
        guard let input = login?.hoursCredential else { fatalError("no duty credential") }
        let session = DutyHoursPasswordSession(credential: input)
        let owner = String(repeating: "e", count: 64)
        let issued = "ha1." + String(repeating: "x", count: 96)
        let auth = try await session.authorization(owner: owner) { request in
            precondition(request.url?.absoluteString == DutyHoursAdminAccess.origin + "/v1/hours/admin-session")
            precondition(request.httpMethod == "POST" && !request.httpShouldHandleCookies)
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            let fields = try JSONDecoder().decode([String:String].self, from: request.httpBody!)
            precondition(fields.count == 2 && fields["owner"] == owner)
            precondition(fields["proof"] == input.map { String(format: "%02x", $0) }.joined())
            return try JSONSerialization.data(withJSONObject: ["token": issued, "expiresAt": Int(Date().timeIntervalSince1970)+1800])
        }
        precondition(auth == "Hours " + issued)
        let cached = try await session.authorization(owner: owner) { _ in fatalError("duplicate exchange") }
        precondition(cached == auth)
        do {
            _ = try await session.authorization(owner: "other") { _ in fatalError("cross-owner exchange") }
            fatalError("cross-owner grant")
        } catch HoursError.permission {}
    }
}
"""
        source = source.replace("ADMIN_SAMPLE", admin).replace("MANAGER_SAMPLE", manager)
        if sys.platform != "darwin":
            self.skipTest("Roles.swift and the native exchange run on the macOS build host")
        with tempfile.TemporaryDirectory() as d:
            src = Path(d) / "Check.swift"
            exe = Path(d) / "login"
            src.write_text(source)
            subprocess.run(["swiftc", "-parse-as-library", "-D", "HOURS_CLOUDBASE_TRIAL", str(src), "-o", str(exe)],
                           timeout=120, check=True)
            subprocess.run([str(exe)], timeout=30, check=True, capture_output=True)
