import hashlib
import json
import tempfile
import unittest
from pathlib import Path

from build_catalog import EXPECTED_IDS, assemble_catalog


class BuildCatalogTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.tag = "language-server-packs-" + "c" * 40
        self.dependencies = {
            "pyright": ["node"],
            "typescript-language-server": ["node"],
            "gopls": ["go"],
            "clangd": ["clang"],
            "rust-analyzer": ["rust"],
        }
        self.assets = {}
        for package_id in sorted(EXPECTED_IDS):
            version = "1.0.0"
            filename = f"{package_id}-{version}.tar.gz"
            archive_bytes = (package_id + "-verified-test-archive").encode()
            archive_path = self.root / filename
            archive_path.write_bytes(archive_bytes)
            manifest = {
                "schema_version": 1,
                "package_id": package_id,
                "display_name": package_id,
                "version": version,
                "platform": {"os": "android-linux", "architecture": "aarch64"},
                "libc": "musl",
                "abi": "alpine-musl-aarch64",
                "archive": {
                    "format": "tar.gz",
                    "url": (
                        "https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/"
                        f"releases/download/{self.tag}/{filename}"
                    ),
                    "size_bytes": len(archive_bytes),
                    "expanded_size_bytes": 128,
                    "sha256": hashlib.sha256(archive_bytes).hexdigest(),
                },
                "install": {
                    "prefix": f"/opt/bisho/language-servers/{package_id}/{version}"
                },
                "executables": {
                    "server": (
                        f"/opt/bisho/language-servers/{package_id}/{version}/bin/"
                        + {
                            "pyright": "pyright-langserver",
                            "typescript-language-server": "typescript-language-server",
                            "gopls": "gopls",
                            "clangd": "clangd",
                            "rust-analyzer": "rust-analyzer",
                        }[package_id]
                    )
                },
                "runtime_dependencies": self.dependencies[package_id],
            }
            (self.root / f"{package_id}-{version}.json").write_text(
                json.dumps(manifest), encoding="utf-8"
            )
            self.assets[package_id] = archive_path

    def tearDown(self):
        self.temp.cleanup()

    def test_builds_catalog_only_after_all_five_assets_verify(self):
        catalog = assemble_catalog(self.root, self.tag)
        self.assertEqual(set(catalog["packages"]), EXPECTED_IDS)
        self.assertEqual(catalog["release_tag"], self.tag)
        self.assertEqual(catalog["packages"]["gopls"]["runtime_dependencies"], ["go"])

    def test_rejects_incomplete_package_set(self):
        (self.root / "rust-analyzer-1.0.0.json").unlink()
        with self.assertRaisesRegex(ValueError, "package set incomplete"):
            assemble_catalog(self.root, self.tag)

    def test_rejects_wrong_archive_digest(self):
        path = self.assets["pyright"]
        original_size = path.stat().st_size
        path.write_bytes(b"x" * original_size)
        with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
            assemble_catalog(self.root, self.tag)

    def test_rejects_invalid_archive_size_digest_metadata(self):
        cases = (
            ("size_bytes", True, "archive size metadata"),
            ("expanded_size_bytes", 1024 * 1024 * 1024 + 1, "expanded size metadata"),
            ("sha256", "not-a-digest", "SHA-256 metadata"),
        )
        for key, value, message in cases:
            with self.subTest(key=key):
                manifest_path = self.root / "pyright-1.0.0.json"
                original = manifest_path.read_text(encoding="utf-8")
                manifest = json.loads(original)
                manifest["archive"][key] = value
                manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
                with self.assertRaisesRegex(ValueError, message):
                    assemble_catalog(self.root, self.tag)
                manifest_path.write_text(original, encoding="utf-8")

    def test_rejects_wrong_runtime_dependency_even_when_archive_is_valid(self):
        manifest_path = self.root / "gopls-1.0.0.json"
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        manifest["runtime_dependencies"] = ["node"]
        manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "runtime dependencies"):
            assemble_catalog(self.root, self.tag)

    def test_rejects_wrong_server_executable_path(self):
        manifest_path = self.root / "clangd-1.0.0.json"
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        manifest["executables"]["server"] = (
            "/opt/bisho/language-servers/clangd/1.0.0/bin/other"
        )
        manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "server executable"):
            assemble_catalog(self.root, self.tag)

    def test_rejects_archive_filename_for_another_package(self):
        manifest_path = self.root / "rust-analyzer-1.0.0.json"
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        manifest["archive"]["url"] = manifest["archive"]["url"].replace(
            "rust-analyzer-1.0.0.tar.gz", "gopls-1.0.0.tar.gz"
        )
        manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "archive filename"):
            assemble_catalog(self.root, self.tag)

    def test_rejects_mixed_release_tags(self):
        manifest_path = self.root / "gopls-1.0.0.json"
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        manifest["archive"]["url"] = manifest["archive"]["url"].replace(
            self.tag, "language-server-packs-" + "d" * 40
        )
        manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "not pinned to this release"):
            assemble_catalog(self.root, self.tag)


if __name__ == "__main__":
    unittest.main()
