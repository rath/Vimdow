import json
import shutil
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]


class SocialImageTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        (self.root / "scripts").mkdir()
        shutil.copy2(ROOT / "scripts/fill-og-template.py", self.root / "scripts")
        for directory in ["content", "artwork"]:
            shutil.copytree(ROOT / "site" / directory, self.root / "site" / directory)

    def fill(self):
        return subprocess.run([sys.executable, self.root / "scripts/fill-og-template.py"],
                              capture_output=True, text=True)

    def test_fills_all_four_previews(self):
        result = self.fill()
        self.assertEqual(result.returncode, 0, result.stderr)
        outputs = result.stdout.splitlines()
        self.assertEqual(len(outputs), 4)
        for output in outputs:
            filled, png = output.split("\t")
            ET.parse(filled)
            self.assertTrue(png.endswith(".png"))

    def test_mismatched_letter_spacing_is_rejected(self):
        path = self.root / "site/artwork/og.json"
        for spacing in [[], [0] * 20]:
            with self.subTest(spacing=spacing):
                config = json.loads(path.read_text())
                config["en"]["headline"]["letterSpacing"] = spacing
                path.write_text(json.dumps(config))
                result = self.fill()
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("one letterSpacing value per line", result.stderr)
