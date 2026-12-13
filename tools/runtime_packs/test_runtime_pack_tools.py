#!/usr/bin/env python3
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
PACKER = TOOLS / "package_runtime.py"
VALIDATOR = TOOLS / "validate_manifest.py"

class RuntimePackToolTests(unittest.TestCase):
    def test_package_is_reproducible_and_valid(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary)
            prefix = base / "prefix"
            binary = prefix / "bin" / "lua"
            binary.parent.mkdir(parents=True)
            binary.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
            binary.chmod(0o755)
            output_a = base / "out-a"
            output_b = base / "out-b"
            common = [
                sys.executable, str(PACKER),
                "--runtime-id", "lua", "--display-name", "Lua",
                "--version", "5.4.8", "--prefix-dir", str(prefix),
                "--libc", "musl", "--abi", "alpine-musl-aarch64",
                "--release-url", "https://example.invalid/runtime.tar.gz",
                "--command", "bin/lua", "--extension", ".lua",
                "--smoke-arg=-e", "--smoke-arg", "print('ok')"
            ]
            subprocess.run(common + ["--output-dir", str(output_a)], check=True)
            subprocess.run(common + ["--output-dir", str(output_b)], check=True)
            archive_a = output_a / "runtime.tar.gz"
            archive_b = output_b / "runtime.tar.gz"
            self.assertEqual(archive_a.read_bytes(), archive_b.read_bytes())
            subprocess.run(
                [sys.executable, str(VALIDATOR), str(output_a / "runtime-manifest.json"), str(archive_a)],
                check=True
            )
            manifest = json.loads((output_a / "runtime-manifest.json").read_text())
            self.assertEqual(manifest["platform"]["architecture"], "aarch64")
            self.assertEqual(manifest["install"]["prefix"], "/opt/bisho/runtimes/lua/5.4.8")
            self.assertEqual(manifest["archive"]["expanded_size_bytes"], binary.stat().st_size)

    def test_python_profile_is_included_in_pack_matrix(self):
        profiles = json.loads((TOOLS / "runtime-profiles.json").read_text())
        python = [item for item in profiles["runtimes"] if item["id"] == "python"]
        self.assertEqual(len(python), 1)
        profile = python[0]
        self.assertEqual(profile["version"], "3.12")
        self.assertEqual(profile["packages"], ["busybox", "python3", "py3-pip"])
        self.assertEqual(profile["command"], "/usr/bin/python3")
        self.assertIn(".py", profile["extensions"])
        self.assertIn("pip", profile["args"][-1])

    def test_rejects_symlink_escape(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary)
            prefix = base / "prefix"
            prefix.mkdir()
            (prefix / "bin").mkdir()
            binary = prefix / "bin" / "lua"
            binary.write_text("#!/bin/sh\nexit 0\n")
            binary.chmod(0o755)
            os.symlink("../../../../outside", prefix / "escape")
            command = [
                sys.executable, str(PACKER), "--runtime-id", "lua",
                "--display-name", "Lua", "--version", "5.4.8",
                "--prefix-dir", str(prefix), "--libc", "musl",
                "--abi", "alpine-musl-aarch64",
                "--release-url", "https://example.invalid/runtime.tar.gz",
                "--command", "bin/lua", "--extension", ".lua",
                "--output-dir", str(base / "out")
            ]
            result = subprocess.run(command, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("symlink escapes", result.stderr)

if __name__ == "__main__":
    unittest.main()
