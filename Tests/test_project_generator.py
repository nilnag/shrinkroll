from pathlib import Path
import tempfile
import unittest

import generate_project


class ProjectGeneratorTests(unittest.TestCase):
    def test_generates_swift6_team_agnostic_project(self) -> None:
        root = Path(__file__).resolve().parent.parent
        with tempfile.TemporaryDirectory() as td:
            out_root = Path(td)
            (out_root / "Sources/ShrinkrollCore").mkdir(parents=True)
            (out_root / "Sources/ShrinkrollApp").mkdir(parents=True)
            (out_root / "Sources/ShrinkrollCore/Core.swift").write_text("public struct Core {}\n")
            (out_root / "Sources/ShrinkrollApp/App.swift").write_text("struct App {}\n")
            (out_root / "PrivacyInfo.xcprivacy").write_text((root / "PrivacyInfo.xcprivacy").read_text())
            (out_root / "Localizable.xcstrings").write_text((root / "Localizable.xcstrings").read_text())
            pbxproj = generate_project.generate_project(out_root)
            text = pbxproj.read_text()

        self.assertIn('"SWIFT_VERSION" = "6.0"', text) if '"SWIFT_VERSION"' in text else self.assertIn('SWIFT_VERSION = "6.0"', text)
        self.assertIn('SWIFT_STRICT_CONCURRENCY = "complete"', text)
        self.assertIn('SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG"', text)
        self.assertIn("PrivacyInfo.xcprivacy", text)
        self.assertNotIn("DEVELOPMENT_TEAM", text)


if __name__ == "__main__":
    unittest.main()
