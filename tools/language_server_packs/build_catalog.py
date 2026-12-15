#!/usr/bin/env python3
"""Assemble the complete immutable catalog from locally verified package assets."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
from urllib.parse import urlsplit

EXPECTED_DEPENDENCIES = {
    "pyright": {"node"},
    "typescript-language-server": {"node"},
    "gopls": {"go"},
    "clangd": {"clang"},
    "rust-analyzer": {"rust"},
}
EXPECTED_EXECUTABLES = {
    "pyright": "bin/pyright-langserver",
    "typescript-language-server": "bin/typescript-language-server",
    "gopls": "bin/gopls",
    "clangd": "bin/clangd",
    "rust-analyzer": "bin/rust-analyzer",
}
EXPECTED_IDS = set(EXPECTED_DEPENDENCIES)
REPOSITORY = "779354992ali-ba/Bisho-IDE-Direct-Build"


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def assemble_catalog(input_dir: Path, release_tag: str) -> dict:
    if not re.fullmatch(r"language-server-packs-[a-f0-9]{40}", release_tag):
        raise ValueError("release tag must pin a 40-character commit SHA")

    manifests: dict[str, dict] = {}
    for path in sorted(input_dir.glob("*.json")):
        if path.name == "server-catalog.json":
            continue
        data = json.loads(path.read_text(encoding="utf-8"))
        package_id = data.get("package_id")
        if package_id not in EXPECTED_IDS or package_id in manifests:
            raise ValueError(f"unexpected or duplicate package manifest: {path.name}")
        if path.name != f"{package_id}-{data.get('version')}.json":
            raise ValueError(f"manifest filename does not match package identity: {path.name}")

        archive = data.get("archive")
        if not isinstance(archive, dict):
            raise ValueError(f"archive metadata missing: {package_id}")
        version = data.get("version")
        if not isinstance(version, str) or not re.fullmatch(
            r"[0-9][A-Za-z0-9.+_-]{0,63}", version
        ):
            raise ValueError(f"invalid package version: {package_id}")
        if data.get("install") != {
            "prefix": f"/opt/bisho/language-servers/{package_id}/{version}"
        }:
            raise ValueError(f"install prefix does not match package identity: {package_id}")
        if data.get("executables") != {
            "server": (
                f"/opt/bisho/language-servers/{package_id}/{version}/"
                f"{EXPECTED_EXECUTABLES[package_id]}"
            )
        }:
            raise ValueError(f"server executable does not match package policy: {package_id}")
        dependencies = data.get("runtime_dependencies")
        if (
            not isinstance(dependencies, list)
            or any(not isinstance(item, str) for item in dependencies)
            or len(dependencies) != len(set(dependencies))
            or set(dependencies) != EXPECTED_DEPENDENCIES[package_id]
        ):
            raise ValueError(f"runtime dependencies do not match package policy: {package_id}")

        archive_url = archive.get("url")
        if not isinstance(archive_url, str):
            raise ValueError(f"archive URL missing: {package_id}")
        uri = urlsplit(archive_url)
        expected_prefix = (
            f"/{REPOSITORY}/releases/download/{release_tag}/"
        )
        if (
            uri.scheme != "https"
            or uri.netloc != "github.com"
            or uri.username is not None
            or uri.password is not None
            or uri.query
            or uri.fragment
            or not re.fullmatch(re.escape(expected_prefix) + r"[A-Za-z0-9._+-]+\.tar\.gz", uri.path)
        ):
            raise ValueError(f"archive is not pinned to this release: {package_id}")

        filename = uri.path.rsplit("/", 1)[-1]
        expected_filename = f"{package_id}-{version}.tar.gz"
        if filename != expected_filename:
            raise ValueError(f"archive filename does not match package identity: {package_id}")
        declared_size = archive.get("size_bytes")
        expanded_size = archive.get("expanded_size_bytes")
        declared_digest = archive.get("sha256")
        if type(declared_size) is not int or not 1 <= declared_size <= 512 * 1024 * 1024:
            raise ValueError(f"invalid archive size metadata: {package_id}")
        if type(expanded_size) is not int or not 1 <= expanded_size <= 1024 * 1024 * 1024:
            raise ValueError(f"invalid expanded size metadata: {package_id}")
        if not isinstance(declared_digest, str) or not re.fullmatch(
            r"[a-f0-9]{64}", declared_digest
        ):
            raise ValueError(f"invalid archive SHA-256 metadata: {package_id}")
        archive_path = input_dir / filename
        if not archive_path.is_file():
            raise ValueError(f"archive asset missing: {filename}")
        actual_size = archive_path.stat().st_size
        if actual_size != declared_size:
            raise ValueError(f"archive size mismatch: {package_id}")
        actual_digest = sha256_file(archive_path)
        if actual_digest != declared_digest:
            raise ValueError(f"archive SHA-256 mismatch: {package_id}")
        if archive.get("format") != "tar.gz":
            raise ValueError(f"unsupported archive format: {package_id}")
        if data.get("schema_version") != 1:
            raise ValueError(f"unsupported manifest schema: {package_id}")
        if data.get("platform") != {"os": "android-linux", "architecture": "aarch64"}:
            raise ValueError(f"unsupported platform: {package_id}")
        if data.get("libc") != "musl" or data.get("abi") != "alpine-musl-aarch64":
            raise ValueError(f"unsupported ABI: {package_id}")
        manifests[package_id] = data
        print(
            f"VERIFIED {package_id} {data.get('version')} "
            f"{actual_size} bytes SHA256={actual_digest}"
        )

    if set(manifests) != EXPECTED_IDS:
        missing = sorted(EXPECTED_IDS - set(manifests))
        extra = sorted(set(manifests) - EXPECTED_IDS)
        raise ValueError(f"package set incomplete: missing={missing}, extra={extra}")

    return {
        "schema_version": 1,
        "release_tag": release_tag,
        "platform": {"os": "android-linux", "architecture": "aarch64"},
        "libc": "musl",
        "abi": "alpine-musl-aarch64",
        "packages": {package_id: manifests[package_id] for package_id in sorted(manifests)},
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input-dir", type=Path, required=True)
    parser.add_argument("--release-tag", required=True)
    parser.add_argument("--output", type=Path, default=Path("server-catalog.json"))
    args = parser.parse_args()
    catalog = assemble_catalog(args.input_dir, args.release_tag)
    try:
        import jsonschema
    except ImportError as error:
        raise SystemExit("install jsonschema before catalog publication") from error
    schema_dir = Path(__file__).resolve().parent
    package_schema = json.loads(
        (schema_dir / "language-server-pack.schema.json").read_text(encoding="utf-8")
    )
    catalog_schema = json.loads(
        (schema_dir / "language-server-catalog.schema.json").read_text(encoding="utf-8")
    )
    for package_id, manifest in catalog["packages"].items():
        jsonschema.validate(manifest, package_schema)
    catalog_schema["properties"]["packages"]["additionalProperties"] = package_schema
    jsonschema.validate(catalog, catalog_schema)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(catalog, indent=2) + "\n", encoding="utf-8")
    print(f"CATALOG_READY {len(catalog['packages'])} packages -> {args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
