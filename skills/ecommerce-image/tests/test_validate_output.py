"""Offline regression tests for file validation and safe report updates."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from PIL import Image


SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "validate_output.py"


class ValidatorTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="ecommerce-spec-test-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.spec_path = self.root / "specs.json"
        self.report = self.root / "report.json"
        self.image = self.root / "image.png"
        Image.new("RGB", (128, 128), "white").save(self.image)
        self.entry = {"id": "main-01", "path": "image.png", "width": 128,
                      "height": 128, "format": "png"}

    def run_check(self, entries=None, count=1, report=None, raw=None):
        self.spec_path.write_text(raw if raw is not None else json.dumps({
            "expected_count": count, "files": [self.entry] if entries is None else entries
        }), encoding="utf-8")
        result = subprocess.run([sys.executable, "-B", str(SCRIPT), str(self.spec_path),
                                 "--report", str(self.report if report is None else report)],
                                capture_output=True, text=True, cwd=self.root.parent)
        return result.returncode, json.loads(result.stdout)

    def test_valid_relative_paths_independent_of_cwd(self):
        code, data = self.run_check()
        self.assertEqual(code, 0)
        self.assertEqual(data["status"], "passed")
        self.assertEqual(json.loads(self.report.read_text()), data)

    def test_dimension_mismatch(self):
        self.assertEqual(self.run_check([{**self.entry, "width": 256}])[0], 1)

    def test_encoded_format_mismatch(self):
        self.assertEqual(self.run_check([{**self.entry, "format": "jpeg"}])[0], 1)

    def test_extension_mismatch(self):
        target = self.root / "wrong.jpg"
        target.write_bytes(self.image.read_bytes())
        self.assertEqual(self.run_check([{**self.entry, "path": str(target)}])[0], 1)

    def test_missing_image(self):
        self.image.unlink()
        self.assertEqual(self.run_check()[0], 1)

    def test_empty_image(self):
        self.image.write_bytes(b"")
        self.assertEqual(self.run_check()[0], 1)

    def test_corrupt_image(self):
        self.image.write_bytes(b"not an image")
        self.assertEqual(self.run_check()[0], 1)

    def test_truncated_image(self):
        data = self.image.read_bytes()
        self.image.write_bytes(data[:len(data) // 2])
        self.assertEqual(self.run_check()[0], 1)

    def test_max_bytes(self):
        self.assertEqual(self.run_check([{**self.entry, "max_bytes": 1}])[0], 1)

    def test_animated_webp(self):
        target = self.root / "animated.webp"
        Image.new("RGB", (128, 128), "red").save(target, save_all=True,
                     append_images=[Image.new("RGB", (128, 128), "blue")], duration=100, loop=0)
        self.assertEqual(self.run_check([{**self.entry, "path": str(target), "format": "webp"}])[0], 1)

    def test_jpg_alias(self):
        target = self.root / "valid.jpg"
        Image.new("RGB", (128, 128)).save(target)
        self.assertEqual(self.run_check([{**self.entry, "path": str(target), "format": "jpg"}])[0], 0)

    def test_count_mismatch(self):
        self.assertEqual(self.run_check(count=2)[0], 1)

    def test_duplicate_ids(self):
        other = self.root / "other.png"
        other.write_bytes(self.image.read_bytes())
        self.assertEqual(self.run_check([self.entry, {**self.entry, "path": str(other)}], count=2)[0], 2)

    def test_duplicate_resolved_paths(self):
        self.assertEqual(self.run_check([self.entry, {**self.entry, "id": "other", "path": "./image.png"}], count=2)[0], 2)

    def test_invalid_field_values(self):
        for entry in ({**self.entry, "width": True}, {**self.entry, "height": 0},
                      {**self.entry, "format": None}, {**self.entry, "max_bytes": -1}):
            with self.subTest(entry=entry):
                self.assertEqual(self.run_check([entry])[0], 2)

    def test_empty_files(self):
        self.assertEqual(self.run_check([])[0], 2)

    def test_nonobject_json(self):
        self.assertEqual(self.run_check(raw="[]")[0], 2)

    def test_boolean_count(self):
        self.assertEqual(self.run_check(count=True)[0], 2)

    def test_error_replaces_previous_passed_report(self):
        self.assertEqual(self.run_check()[0], 0)
        self.assertEqual(self.run_check(raw="invalid json")[0], 2)
        self.assertEqual(json.loads(self.report.read_text())["status"], "error")

    def test_missing_input_replaces_previous_report(self):
        self.assertEqual(self.run_check()[0], 0)
        self.spec_path.unlink()
        result = subprocess.run([sys.executable, "-B", str(SCRIPT), str(self.spec_path),
                                 "--report", str(self.report)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(json.loads(self.report.read_text())["status"], "error")

    def test_report_cannot_overwrite_input(self):
        self.assertEqual(self.run_check(report=self.spec_path)[0], 2)
        self.assertEqual(json.loads(self.spec_path.read_text())["expected_count"], 1)

    def test_report_cannot_overwrite_image(self):
        before = self.image.read_bytes()
        self.assertEqual(self.run_check(report=self.image)[0], 2)
        self.assertEqual(self.image.read_bytes(), before)

    def test_report_cannot_follow_symlink_to_image(self):
        alias = self.root / "alias.json"
        alias.symlink_to(self.image)
        before = self.image.read_bytes()
        self.assertEqual(self.run_check(report=alias)[0], 2)
        self.assertEqual(self.image.read_bytes(), before)

    def test_report_cannot_follow_hardlink_to_image(self):
        alias = self.root / "alias.json"
        os.link(self.image, alias)
        before = self.image.read_bytes()
        self.assertEqual(self.run_check(report=alias)[0], 2)
        self.assertEqual(self.image.read_bytes(), before)

    def test_report_cannot_follow_hardlink_to_specs(self):
        self.run_check()
        alias = self.root / "alias.json"
        os.link(self.spec_path, alias)
        self.assertEqual(self.run_check(report=alias)[0], 2)
        self.assertEqual(json.loads(self.spec_path.read_text())["expected_count"], 1)

    def test_report_cannot_overwrite_other_json(self):
        self.report.write_text('{"unrelated": true}')
        self.assertEqual(self.run_check()[0], 2)
        self.assertEqual(json.loads(self.report.read_text()), {"unrelated": True})


if __name__ == "__main__":
    unittest.main()
