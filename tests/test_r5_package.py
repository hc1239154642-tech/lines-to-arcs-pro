"""R5 RBZ must not overwrite R4/Round3 and must match every verified source byte."""
import hashlib
import json
import subprocess
import sys
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "tools" / "build_r5_test_rbz.py"
DIST = ROOT / "dist"
VERSION = json.loads((ROOT / "VERSION.json").read_text(encoding="utf-8"))
PACKAGE = DIST / ("Lines_To_Arcs_" + VERSION["version"] + "_R5_TEST.rbz")
MANIFEST = Path(str(PACKAGE) + ".manifest.json")
ORIGINAL_ID = "lines_to_arcs_3_vectorp1_round3_geom_test"
R4_ID = "lines_to_arcs_3_r4_geomscale_test"
R5_ID = "lines_to_arcs_3_r5_precision_test"


class IsolatedR5PackageTest(unittest.TestCase):
    def test_installed_identity_is_not_round3(self):
        with zipfile.ZipFile(PACKAGE) as z:
            names = z.namelist()
            self.assertIn(R5_ID + ".rb", names)
            self.assertIn(R5_ID + "/loader.rb", names)
            self.assertIn(R5_ID + "/lib/lines_to_arcs3/precision_certificate.rb", names)
            self.assertNotIn(ORIGINAL_ID + ".rb", names)
            self.assertNotIn(R4_ID + ".rb", names)
            self.assertFalse(any(n.startswith(ORIGINAL_ID + "/") for n in names))
            self.assertFalse(any(n.startswith(R4_ID + "/") for n in names))
            root = z.read(R5_ID + ".rb").decode("utf-8")
            self.assertIn("SketchupExtension.new('Lines To Arcs 3.0 R5 Precision TEST'", root)
            self.assertIn(R5_ID + "/loader", root)
            self.assertIn(VERSION["full_version"], root)
            loader = z.read(R5_ID + "/loader.rb").decode("utf-8")
            self.assertIn("Lines To Arcs 3 R5 Precision TEST", loader)

    def test_each_source_byte_matches_manifest_and_archive(self):
        data = json.loads(MANIFEST.read_text(encoding="utf-8"))
        self.assertEqual(data["installed_extension_id"], R5_ID)
        self.assertEqual(data["source_extension_id"], ORIGINAL_ID)
        self.assertEqual(data["status"], "TEST_ONLY_NOT_SKETCHUP_HOST_CERTIFIED")
        self.assertEqual(data["host_acceptance"], "NOT_RUN")
        self.assertEqual(data["installed_version"], VERSION["full_version"])
        self.assertEqual(data["core_version"], VERSION["version"])
        self.assertEqual(data["release_gates"]["windows_sketchup_2026"], "NOT_RUN")
        self.assertEqual(data["rbz_sha256"], hashlib.sha256(PACKAGE.read_bytes()).hexdigest())
        with zipfile.ZipFile(PACKAGE) as z:
            self.assertEqual(set(z.namelist()), {f["installed"] for f in data["files"]})
            for entry in data["files"]:
                src = (ROOT / entry["source"]).read_bytes()
                packaged = z.read(entry["installed"])
                self.assertEqual(entry["source_sha256"], hashlib.sha256(src).hexdigest())
                self.assertEqual(entry["installed_sha256"], hashlib.sha256(packaged).hexdigest())
                self.assertEqual(entry["bytes"], len(packaged))
        self.assertGreaterEqual(data["total_file_count"], 20)

    def test_package_build_is_deterministic(self):
        original = hashlib.sha256(PACKAGE.read_bytes()).hexdigest()
        p = subprocess.run([sys.executable, str(BUILD)], text=True, capture_output=True, timeout=30)
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertEqual(original, hashlib.sha256(PACKAGE.read_bytes()).hexdigest())


if __name__ == "__main__":
    unittest.main()
