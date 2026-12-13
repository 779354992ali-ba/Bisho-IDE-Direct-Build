#!/usr/bin/env python3
"""Create a reproducible Bisho ARM64 runtime pack from a prepared prefix."""
import argparse
import gzip
import hashlib
import json
import os
import re
import stat
import tarfile
from pathlib import Path, PurePosixPath

ROOT_PREFIX = PurePosixPath("opt/bisho/runtimes")

def digest(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()

def safe_tree(root: Path):
    root_real = root.resolve(strict=True)
    for current, dirs, files in os.walk(root, followlinks=False):
        current_path = Path(current)
        for name in sorted(dirs + files):
            item = current_path / name
            info = item.lstat()
            if stat.S_ISDIR(info.st_mode) or stat.S_ISREG(info.st_mode):
                continue
            if stat.S_ISLNK(info.st_mode):
                target = os.readlink(item)
                if os.path.isabs(target):
                    raise ValueError(f"absolute symlink is forbidden: {item}")
                resolved = (item.parent / target).resolve(strict=False)
                if os.path.commonpath((str(root_real), str(resolved))) != str(root_real):
                    raise ValueError(f"symlink escapes runtime prefix: {item} -> {target}")
                continue
            raise ValueError(f"special file is forbidden: {item}")

def add_tree(tar: tarfile.TarFile, root: Path, archive_root: PurePosixPath):
    safe_tree(root)
    entries = [root] + sorted(root.rglob("*"), key=lambda p: p.relative_to(root).as_posix())
    for item in entries:
        relative = item.relative_to(root)
        name = archive_root.as_posix() if str(relative) == "." else (archive_root / PurePosixPath(relative.as_posix())).as_posix()
        info = tar.gettarinfo(str(item), arcname=name)
        info.uid = info.gid = 0
        info.uname = info.gname = ""
        info.mtime = 0
        if info.isfile():
            with item.open("rb") as stream:
                tar.addfile(info, stream)
        else:
            tar.addfile(info)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime-id", required=True)
    parser.add_argument("--display-name", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--prefix-dir", required=True, type=Path)
    parser.add_argument("--libc", required=True, choices=("musl", "glibc"))
    parser.add_argument("--abi", required=True)
    parser.add_argument("--release-url", required=True, help="Final immutable HTTPS URL for runtime.tar.gz")
    parser.add_argument("--command", required=True, help="Executable path relative to prefix-dir")
    parser.add_argument("--extension", action="append", required=True)
    parser.add_argument("--smoke-arg", action="append", default=[])
    parser.add_argument("--required-library", action="append", default=[])
    parser.add_argument("--environment-json", default="{}")
    parser.add_argument("--output-dir", required=True, type=Path)
    args = parser.parse_args()

    if not re.fullmatch(r"[a-z0-9][a-z0-9-]{1,31}", args.runtime_id):
        parser.error("runtime-id must be 2-32 lowercase letters, digits, or hyphens")
    command_relative = PurePosixPath(args.command)
    if command_relative.is_absolute() or ".." in command_relative.parts:
        parser.error("command must be a relative path inside prefix-dir")
    if not args.version or "/" in args.version or ".." in args.version:
        parser.error("version must be a simple path-safe version string")
    prefix = args.prefix_dir.resolve(strict=True)
    if not prefix.is_dir():
        parser.error("prefix-dir must be a directory")
    command = prefix / command_relative
    if not command.is_file() or not os.access(command, os.X_OK):
        parser.error(f"command is missing or not executable: {command}")
    try:
        environment = json.loads(args.environment_json)
    except json.JSONDecodeError as exc:
        parser.error(f"invalid environment-json: {exc}")
    if not isinstance(environment, dict) or any(not isinstance(k, str) or not isinstance(v, str) for k, v in environment.items()):
        parser.error("environment-json must be an object containing string values")
    if not args.release_url.startswith("https://"):
        parser.error("release-url must be HTTPS")

    archive_root = ROOT_PREFIX / args.runtime_id / args.version
    args.output_dir.mkdir(parents=True, exist_ok=True)
    archive_path = args.output_dir / "runtime.tar.gz"
    with archive_path.open("wb") as raw:
        with gzip.GzipFile(fileobj=raw, mode="wb", filename="", mtime=0) as compressed:
            with tarfile.open(fileobj=compressed, mode="w", format=tarfile.PAX_FORMAT) as tar:
                add_tree(tar, prefix, archive_root)

    archive_size = archive_path.stat().st_size
    expanded_size = sum(
        item.stat().st_size
        for item in prefix.rglob("*")
        if item.is_file() and not item.is_symlink()
    )
    archive_sha = digest(archive_path)
    absolute_command = "/" + (archive_root / command_relative).as_posix()
    manifest = {
        "schema_version": 1,
        "runtime_id": args.runtime_id,
        "display_name": args.display_name,
        "version": args.version,
        "platform": {"os": "android-linux", "architecture": "aarch64"},
        "libc": args.libc,
        "abi": args.abi,
        "archive": {
            "format": "tar.gz",
            "url": args.release_url,
            "size_bytes": archive_size,
            "expanded_size_bytes": expanded_size,
            "sha256": archive_sha
        },
        "install": {"prefix": "/" + archive_root.as_posix(), "strip_components": 0},
        "execution": {
            "command": absolute_command,
            "arguments": [],
            "extensions": sorted(set(args.extension)),
            "environment": environment,
            "required_libraries": sorted(set(args.required_library))
        },
        "smoke_test": {
            "command": absolute_command,
            "arguments": args.smoke_arg,
            "expected_exit_code": 0,
            "timeout_seconds": 30
        }
    }
    manifest_path = args.output_dir / "runtime-manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    (args.output_dir / "SHA256SUMS").write_text(
        f"{archive_sha}  runtime.tar.gz\n{digest(manifest_path)}  runtime-manifest.json\n",
        encoding="ascii"
    )
    print(f"Created {archive_path} ({archive_size} bytes)")
    print(f"SHA-256: {archive_sha}")
    print(f"Manifest: {manifest_path}")

if __name__ == "__main__":
    main()
