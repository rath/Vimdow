import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
STUB = r"""
import json
import os
import pathlib
import plistlib
import shutil
import subprocess
import sys

name = pathlib.Path(sys.argv[0]).name
args = sys.argv[1:]
failure = os.environ.get("FAIL_AT")

def fail_at(stage):
    if failure == stage:
        sys.exit(23)

if name == "git":
    if args[0] == "status":
        fail_at("status")
    elif args[0] == "rev-parse":
        if args[-1] == "HEAD":
            print("changed" if pathlib.Path("changed").exists() else "original")
            sys.exit(0)
        sys.exit(1)
    elif args[0] == "tag":
        fail_at("tag")
        pathlib.Path("tagged").write_text(" ".join(args))
elif name == "security":
    print('1) 0000000000000000000000000000000000000000 "Developer ID Application: Fixture (AAAAAAAAAA)"')
elif name == "xcodebuild":
    if "archive" in args:
        fail_at("archive")
        pathlib.Path(args[args.index("-archivePath") + 1]).mkdir()
    if "-exportArchive" in args:
        fail_at("export")
        app = pathlib.Path(args[args.index("-exportPath") + 1]) / "Vimdow.app/Contents"
        (app / "MacOS").mkdir(parents=True)
        (app / "MacOS/Vimdow").write_text("fixture")
        (app / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleShortVersionString": "1.2.3", "CFBundleVersion": "7",
        }))
elif name == "lipo":
    print("x86_64 arm64")
elif name == "file":
    fail_at("file")
    print("Mach-O universal binary" if args[-1].endswith("/Vimdow") else "data")
elif name == "otool":
    fail_at("otool")
    path = "/tmp/development" if failure == "rpath" else "@executable_path/../Frameworks"
    print(f"         path {path} (offset 12)")
elif name == "codesign" and "-dvv" in args:
    print("Authority=Developer ID Application: Fixture\nCodeDirectory flags=runtime", file=sys.stderr)
elif name == "xcrun":
    if args[:2] == ["notarytool", "submit"]:
        fail_at("notary")
        print(json.dumps({"status": "Accepted"}))
    if args[:2] == ["stapler", "staple"]:
        fail_at("staple")
elif name == "ditto":
    if pathlib.Path(args[-1]).name == "Vimdow.zip":
        fail_at("zip")
        if failure == "head":
            pathlib.Path("changed").touch()
    pathlib.Path(args[-1]).write_text("complete zip")
elif name == "curl":
    fail_at("download")
    output = pathlib.Path(args[args.index("-o") + 1])
    output.write_text("PretendardVariable.subset.1.woff2" if output.suffix == ".css" else "downloaded")
elif name == "pyftsubset":
    fail_at("subset")
    output = next(arg.split("=", 1)[1] for arg in args if arg.startswith("--output-file="))
    pathlib.Path(output).write_text("subset")
elif name == "mv":
    if pathlib.Path(args[0]).name == "output":
        fail_at("publish")
    sys.exit(subprocess.call(["/bin/mv", *args]))
"""


class OutputTransactionTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        for name in ["git", "security", "xcodebuild", "lipo", "file", "otool", "codesign", "xcrun", "spctl",
                     "ditto", "curl", "pyftsubset", "mv"]:
            executable = self.bin / name
            executable.write_text(f"#!{sys.executable}\n" + STUB)
            executable.chmod(0o755)
        (self.root / "scripts").mkdir()
        for script in ["release.sh", "generate-site-fonts.sh"]:
            shutil.copy2(ROOT / "scripts" / script, self.root / "scripts" / script)
        setup = self.root / "scripts/setup.sh"
        setup.write_text("#!/bin/sh\nexit 0\n")
        setup.chmod(0o755)
        (self.root / "project.yml").write_text('MARKETING_VERSION: "1.2.3"\nCURRENT_PROJECT_VERSION: "7"\n')

    def run_script(self, script, failure=""):
        environment = dict(os.environ, PATH=f"{self.bin}:/usr/bin:/bin:/usr/sbin:/sbin", FAIL_AT=failure)
        return subprocess.run(["/bin/bash", self.root / "scripts" / script], cwd=self.root,
                              env=environment, capture_output=True, text=True, timeout=30)

    def test_release_failures_preserve_the_previous_zip(self):
        output = self.root / "build/release"
        output.mkdir(parents=True)
        archive = output / "Vimdow.zip"
        for failure in ["status", "archive", "export", "file", "otool", "rpath", "notary", "staple",
                        "zip", "publish", "tag", "head"]:
            with self.subTest(failure=failure):
                archive.write_bytes(b"previous release")
                (self.root / "tagged").unlink(missing_ok=True)
                result = self.run_script("release.sh", failure)
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertEqual(archive.read_bytes(), b"previous release", result.stderr)
                self.assertFalse((self.root / "tagged").exists())
                self.assertEqual(list((self.root / "build").glob(".release*")), [])
        (self.root / "changed").unlink(missing_ok=True)
        result = self.run_script("release.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(archive.read_text(), "complete zip")
        self.assertIn("original", (self.root / "tagged").read_text().split())
        self.assertIn("Built build/release/Vimdow.zip", result.stdout)

    def test_failed_tag_leaves_no_first_release(self):
        result = self.run_script("release.sh", "tag")
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertFalse((self.root / "build/release").exists())
        self.assertEqual(list((self.root / "build").glob(".release*")), [])

    def test_font_failures_preserve_every_previous_asset(self):
        output = self.root / "site/static/fonts"
        output.mkdir(parents=True)
        for index in range(98):
            (output / f"asset{index}").write_bytes(f"original {index}".encode())
        original = {path.name: path.read_bytes() for path in output.iterdir()}
        for failure in ["download", "subset", "publish"]:
            with self.subTest(failure=failure):
                result = self.run_script("generate-site-fonts.sh", failure)
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertEqual({path.name: path.read_bytes() for path in output.iterdir()}, original)
                self.assertEqual(list(output.parent.glob(".fonts*")), [])
        result = self.run_script("generate-site-fonts.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((output / "iosevka-400.woff2").is_file())
        self.assertTrue((output / "pretendard/woff2-dynamic-subset/PretendardVariable.subset.1.woff2").is_file())
        self.assertTrue((output / "LICENSE-Iosevka.txt").is_file())
        self.assertTrue((output / "pretendard/LICENSE.txt").is_file())
        self.assertFalse((output / "asset0").exists())
