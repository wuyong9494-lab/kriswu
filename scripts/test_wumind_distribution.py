import plistlib
import subprocess
import tempfile
import unittest
from pathlib import Path
import wumind_distribution as signing


class DistributionTests(unittest.TestCase):
    team = "TESTTEAM01"

    def test_extension_set(self):
        with tempfile.TemporaryDirectory() as temp:
            app = Path(temp) / "a.app"
            for name in signing.FILES:
                child = app if name == signing.BUNDLE else app / "PlugIns" / (name + ".appex")
                child.mkdir(parents=True,exist_ok=True)
                (child/"Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier":name}))
            self.assertEqual(list(signing.bundles(app))[-1], signing.BUNDLE)
            (app/"PlugIns"/"unexpected.appex").mkdir()
            (app/"PlugIns"/"unexpected.appex"/"Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier":"unknown"}))
            with self.assertRaises(signing.FlightError):
                signing.bundles(app)

    def test_only_matching_distribution(self):
        valid = "TeamIdentifier=" + self.team + "\nAuthority=Apple Distribution: Testing"
        signing.check_authority(valid,self.team)
        for other in ("",valid.replace("Distribution", "Development"),valid+"\nSignature=adhoc",
                      valid.replace(self.team,"wrong")):
            with self.assertRaises(signing.FlightError):
                signing.check_authority(other,self.team)

    def test_entitlements(self):
        app = {"com.apple.security.application-groups":[signing.GROUP],
               "com.apple.developer.team-identifier":self.team,
               "application-identifier":self.team+"."+signing.BUNDLE,
               **{c:True for c in signing.CAPABILITIES}}
        signing.check_permissions(app,signing.BUNDLE,self.team)
        for field in app:
            with self.assertRaises(signing.FlightError):
                signing.check_permissions({k:v for k,v in app.items() if k!=field},signing.BUNDLE,self.team)
        with self.assertRaises(signing.FlightError):
            signing.check_permissions(dict(app,**{"get-task-allow":True}),signing.BUNDLE,self.team)

    def test_export_checks_precede_the_only_ipa_upload(self):
        path = Path(__file__).resolve().parents[1] / ".github/workflows/unity-uaal-ios.yml"
        source=path.read_text()
        run=source.split("- name: Sign and upload Testing once",1)[1].split("        run: |",1)[1].split("\n      - uses:",1)[0]
        subprocess.run(["bash","-n"],input="\n".join(line[10:] for line in run.splitlines()),text=True,check=True)
        self.assertEqual(run.count("xcrun altool --upload-app"),1)
        self.assertLess(run.index("wumind_distribution.py verify"),run.index("xcrun altool --upload-app"))
        self.assertIn("DESTINATION=export",run)
        self.assertNotIn("revoke",run.lower())
