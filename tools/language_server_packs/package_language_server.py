#!/usr/bin/env python3
"""Create a deterministic, policy-constrained Bisho language-server package."""

from __future__ import annotations

import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import tarfile
from typing import Iterable
from urllib.parse import urlsplit

REPOSITORY = "779354992ali-ba/Bisho-IDE-Direct-Build"
PACKAGE_DEPENDENCIES = {
    "pyright": ["node"],
    "typescript-language-server": ["node"],
    "gopls": ["go"],
    "clangd": ["clang"],
    "rust-analyzer": ["rust"],
}
PACKAGE_EXECUTABLES = {
    "pyright": "bin/pyright-langserver",
    "typescript-language-server": "bin/typescript-language-server",
    "gopls": "bin/gopls",
    "clangd": "bin/clangd",
    "rust-analyzer": "bin/rust-analyzer",
}
MAX_ARCHIVE_BYTES = 512 * 1024 * 1024
MAX_EXPANDED_BYTES = 1024 * 1024 * 1024
MAX_ENTRIES = 100_000


def safe_relative_path(value: str) -> PurePosixPath:
    path = PurePosixPath(value)
    if (
        not value
        or path.is_absolute()
        or "\\" in value
        or any(part in ("", ".", "..") for part in path.parts)
    ):
        raise ValueError(f"unsafe relative path: {value!r}")
    return path


def inventory(root: Path) -> tuple[list[Path], int]:
    if not root.is_dir():
        raise ValueError("staging directory does not exist")
    files: list[Path] = []
    expanded = 0
    for path in sorted(root.rglob("*")):
        relative = path.relative_to(root)
        safe_relative_path(relative.as_posix())
        if path.is_symlink():
            raise ValueError(f"symlinks are not permitted: {relative}")
        if path.is_dir():
            continue
        if not path.is_file():
            raise ValueError(f"special filesystem entry is not permitted: {relative}")
        files.append(path)
        expanded += path.stat().st_size
        if len(files) > MAX_ENTRIES:
            raise ValueError("package contains too many files")
        if expanded > MAX_EXPANDED_BYTES:
            raise ValueError("expanded package exceeds the 1 GiB limit")
    if not files:
        raise ValueError("staging directory is empty")
    return files, expanded


def deterministic_archive(\n    root: Path, files: Iterable[Path], output: Path, archive_prefix: str\n) -> None:
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("wb") as raw:
        with gzip.GzipFile(fileobj=raw, mode="wb", filename="", mtime=0, compresslevel=9) as gz:
            with tarfile.open(fileobj=gz, mode="w", format=tarfile.PAX_FORMAT) as archive:
                for path in files:
                    relative = path.relative_to(root).as_posix()
                    safe_prefix = safe_relative_path(archive_prefix)
                    info = archive.gettarinfo(
                        str(path), arcname=f"{safe_prefix.as_posix()}/{relative}"
                    )
                    info.uid = 0
                    info.gid = 0
                    info.uname = ""
                    info.gname = ""
                    info.mtime = 0
                    info.pax_headers = {}
                    with path.open("rb") as stream:
                        archive.addfile(info, stream)
    if output.stat().st_size <= 0 or output.stat().st_size > MAX_ARCHIVE_BYTES:
        output.unlink(missing_ok=True)
        raise ValueError("compressed archive is empty or exceeds the 512 MiB limit")


def build_manifest(args: argparse.Namespace, archive: Path, expanded: int) -> dict:
    package_id = args.package_id
    version = args.version
    if package_id not in PACKAGE_DEPENDENCIES:
        raise ValueError("unsupported package id")
    if not re.fullmatch(r"[0-9][A-Za-z0-9.+_-]{0,63}", version):
        raise ValueError("invalid package version")
    if not re.fullmatch(r"language-server-packs-[a-f0-9]{40}", args.release_tag):
        raise ValueError("release tag must pin a 40-character commit SHA")
    if args.server_path != PACKAGE_EXECUTABLES[package_id]:
        raise ValueError("server executable path does not match package policy")
    if not args.license.strip() or len(args.license) > 120:
        raise ValueError("license identifier is missing or too long")
    source = urlsplit(args.source)
    if (
        source.scheme != "https"
        or not source.hostname
        or source.username is not None
        or source.password is not None
        or source.query
        or source.fragment
    ):
        raise ValueError("source must be a stable HTTPS URL")
    if not args.display_name.strip() or len(args.display_name) > 80:
        raise ValueError("display name is missing or too long")
    if not args.smoke_arg or len(args.smoke_arg) > 16:
        raise ValueError("provide 1 to 16 smoke-test arguments")
    if any(len(value) > 256 or "\x00" in value for value in args.smoke_arg):
        raise ValueError("invalid smoke-test argument")

    hasher = hashlib.sha256()
    with archive.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            hasher.update(chunk)
    digest = hasher.hexdigest()
    prefix = f"/opt/bisho/language-servers/{package_id}/{version}"
    base = f"https://github.com/{REPOSITORY}/releases/download/{args.release_tag}"
    return {
        "schema_version": 1,
        "package_id": package_id,
        "display_name": args.display_name,
        "version": version,
        "platform": {"os": "android-linux", "architecture": "aarch64"},
        "libc": "musl",
        "abi": "alpine-musl-aarch64",
        "archive": {
            "format": "tar.gz",
            "url": f"{base}/{archive.name}",
            "size_bytes": archive.stat().st_size,
            "expanded_size_bytes": expanded,
            "sha256": digest,
        },
        "install": {"prefix": prefix},
        "executables": {"server": f"{prefix}/{args.server_path}"},
        "runtime_dependencies": PACKAGE_DEPENDENCIES[package_id],
        "smoke_test": {
            "arguments": args.smoke_arg,
            "expected_exit_code": 0,
            "timeout_seconds": args.smoke_timeout,
        },
        "license": args.license,
        "source": args.source,
    }


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--package-id", required=True, choices=sorted(PACKAGE_DEPENDENCIES))
    parser.add_argument("--version", required=True)
    parser.add_argument("--staging-dir", type=Path, required=True)
    parser.add_argument("--release-tag", required=True)
    parser.add_argument("--display-name", required=True)
    parser.add_argument("--server-path", required=True)
    parser.add_argument("--smoke-arg", action="append", default=[])
    parser.add_argument("--smoke-timeout", type=int, default=15)
    parser.add_argument("--license", required=True)
    parser.add_argument("--source", required=True)
    parser.add_argument("--output-dir", type=Path, default=Path("dist/language-server-packs"))
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    if not 1 <= args.smoke_timeout <= 60:
        raise SystemExit("smoke timeout must be between 1 and 60 seconds")
    server_path = safe_relative_path(args.server_path)
    files, expanded = inventory(args.staging_dir)
    executable = args.staging_dir.joinpath(*server_path.parts)
    if not executable.is_file() or not os.access(executable, os.X_OK):
        raise SystemExit(f"server executable is missing or not executable: {server_path}")

    args.output_dir.mkdir(parents=True, exist_ok=True)
    archive = args.output_dir / f"{args.package_id}-{args.version}.tar.gz"
    manifest_path = args.output_dir / f"{args.package_id}-{args.version}.json"
    archive_prefix = f"opt/bisho/language-servers/{args.package_id}/{args.version}"
    deterministic_archive(args.staging_dir, files, archive, archive_prefix)
    manifest = build_manifest(args, archive, expanded)
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({
        "package_id": args.package_id,
        "archive": str(archive),
        "manifest": str(manifest_path),
        "archive_bytes": archive.stat().st_size,
        "expanded_bytes": expanded,
        "sha256": manifest["archive"]["sha256"],
    }, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
