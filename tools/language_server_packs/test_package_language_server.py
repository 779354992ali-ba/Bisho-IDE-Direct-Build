import argparse
import hashlib
import importlib.util
import tempfile
import unittest
from pathlib import Path


MODULE_PATH = Path(__file__).with_name("package_language_server.py")
SPEC = importlib.util.spec_from_file_location("package_language_server", MODULE_PATH)
PACKAGER = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(PACKAGER)


class LanguageServerPackagerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.stage = self.root / "stage"
        (self.stage / "bin").mkdir(parents=True)
        self.executable = self.stage / "bin" / "pyright-langserver"
        self.executable.write_text("#!/bin/sh\necho test\n", encoding="utf-8")
        self.executable.chmod(0o755)
        (self.stage / "node_modules" / "pyright").mkdir(parents=True)
        (self.stage / "node_modules" / "pyright" / "langserver.index.js").write_text(
            "process.exit(0);\n", encoding="utf-8"
        )

    def tearDown(self):
        self.temp.cleanup()

    def args(self, **overrides):
        values = {
            "package_id": "pyright",
            "version": "1.1.400",
            "staging_dir": self.stage,
            "release_tag": "language-server-packs-" + "b" * 40,
            "display_name": "Pyright",
            "server_path": "bin/pyright-langserver",
            "smoke_arg": ["--version"],
            "smoke_timeout": 15,
            "license": "MIT",
            "source": "https://github.com/microsoft/pyright",
            "output_dir": self.root / "dist",
        }
        values.update(overrides)
        return argparse.Namespace(**values)

    def test_inventory_counts_regular_file_bytes(self):
        files, expanded = PACKAGER.inventory(self.stage)
        expected = sum(path.stat().st_size for path in files)
        self.assertEqual(expanded, expected)
        self.assertGreaterEqual(len(files), 2)

    def test_rejects_symlink_entries(self):
        link = self.stage / "bin" / "link"
        link.symlink_to(self.executable)
        with self.assertRaisesRegex(ValueError, "symlinks"):
            PACKAGER.inventory(self.stage)

    def test_rejects_unsafe_relative_paths(self):
        for value in ("../escape", "/absolute", "bin/../escape", "bin\\escape"):
            with self.subTest(value=value):
                with self.assertRaises(ValueError):
                    PACKAGER.safe_relative_path(value)

    def test_creates_deterministic_tar_and_pinned_manifest(self):
        files, expanded = PACKAGER.inventory(self.stage)
        first = self.root / "first.tar.gz"
        second = self.root / "second.tar.gz"
        PACKAGER.deterministic_archive(self.stage, files, first, "opt/bisho/language-servers/pyright/1.1.400")
        PACKAGER.deterministic_archive(self.stage, files, second, "opt/bisho/language-servers/pyright/1.1.400")
        self.assertEqual(first.read_bytes(), second.read_bytes())
        import tarfile
        with tarfile.open(first, "r:gz") as packaged:
            names = packaged.getnames()
        self.assertIn("opt/bisho/language-servers/pyright/1.1.400/bin/pyright-langserver", names)

        manifest = PACKAGER.build_manifest(self.args(), first, expanded)
        self.assertEqual(manifest["package_id"], "pyright")
        self.assertEqual(manifest["runtime_dependencies"], ["node"])
        self.assertEqual(manifest["archive"]["expanded_size_bytes"], expanded)
        self.assertEqual(
            manifest["archive"]["sha256"],
            hashlib.sha256(first.read_bytes()).hexdigest(),
        )
        self.assertIn(
            self.args().release_tag,
            manifest["archive"]["url"],
        )

    def test_rejects_wrong_executable_path_and_unpinned_release(self):
        files, expanded = PACKAGER.inventory(self.stage)
        archive = self.root / "package.tar.gz"
        PACKAGER.deterministic_archive(self.stage, files, archive, "opt/bisho/language-servers/pyright/1.1.400")
        with self.assertRaisesRegex(ValueError, "executable path"):
            PACKAGER.build_manifest(
                self.args(server_path="bin/not-pyright"), archive, expanded
            )
        with self.assertRaisesRegex(ValueError, "release tag"):
            PACKAGER.build_manifest(
                self.args(release_tag="language-server-packs-latest"),
                archive,
                expanded,
            )

    def test_rejects_invalid_source_and_nul_smoke_argument(self):
        files, expanded = PACKAGER.inventory(self.stage)
        archive = self.root / "package.tar.gz"
        PACKAGER.deterministic_archive(
            self.stage, files, archive, "opt/bisho/language-servers/pyright/1.1.400"
        )
        with self.assertRaisesRegex(ValueError, "source"):
            PACKAGER.build_manifest(
                self.args(source="https://user@example.com/source?token=secret"),
                archive,
                expanded,
            )
        with self.assertRaisesRegex(ValueError, "smoke-test argument"):
            PACKAGER.build_manifest(
                self.args(smoke_arg=["--version\x00;id"]),
                archive,
                expanded,
            )


if __name__ == "__main__":
    unittest.main()
