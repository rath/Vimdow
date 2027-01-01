import importlib.util
import json
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]


class SiteBuildTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.site = Path(temporary.name).resolve() / "site"
        shutil.copytree(ROOT / "site", self.site, ignore=shutil.ignore_patterns("dist", ".dist-*", "__pycache__"))
        spec = importlib.util.spec_from_file_location("site_build", self.site / "build.py")
        self.builder = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.builder)
        self.dist = self.site / "dist"
        self.dist.mkdir()
        (self.dist / "old.txt").write_text("old site")

    def assert_previous_site(self):
        self.assertEqual(list(self.dist.iterdir()), [self.dist / "old.txt"])
        self.assertEqual((self.dist / "old.txt").read_text(), "old site")
        self.assertEqual(list(self.site.glob(".dist-*")), [])

    def test_build_checks_links_against_new_files_and_keeps_the_previous_site_on_error(self):
        template = self.site / "templates/index.html"
        with template.open("a") as output:
            output.write('<a href="/old.txt">Old file</a>')
        with self.assertRaisesRegex(self.builder.BuildError, "broken link /old.txt"):
            self.builder.build()
        self.assert_previous_site()

    def test_failed_publication_restores_the_previous_site(self):
        rename = Path.rename
        failed = False

        def fail_once(source, target):
            nonlocal failed
            if target == self.dist and not failed:
                failed = True
                raise OSError("publication failed")
            return rename(source, target)

        with patch.object(Path, "rename", fail_once), self.assertRaisesRegex(OSError, "publication failed"):
            self.builder.build()
        self.assert_previous_site()

    def test_page_paths_must_stay_in_the_new_site_and_be_unique(self):
        shared = self.site / "content/_shared.json"
        config = json.loads(shared.read_text())
        for path in ["/../../dist/", "/"]:
            with self.subTest(path=path):
                config["languages"][1]["path"] = path
                shared.write_text(json.dumps(config))
                with self.assertRaisesRegex(self.builder.BuildError, "invalid or duplicate page path"):
                    self.builder.build()
                self.assert_previous_site()

    def test_success_replaces_stale_files_and_includes_all_languages(self):
        self.builder.build()
        self.assertFalse((self.dist / "old.txt").exists())
        for language in ["", "ko", "ja", "zh"]:
            self.assertTrue((self.dist / language / "index.html").is_file())
        self.assertEqual(list(self.site.glob(".dist-*")), [])
