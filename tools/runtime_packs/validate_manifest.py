#!/usr/bin/env python3
"""Validate Bisho Runtime Pack manifests using only the Python standard library."""
import hashlib
import json
import re
import sys
import tarfile
from pathlib import Path, PurePosixPath
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parent

def fail(message: str) -> None:
    raise SystemExit(f"ERROR: {message}")

def validate(data: dict) -> None:
    required = {"schema_version", "runtime_id", "display_name", "version", "platform",
                "libc", "abi", "archive", "install", "execution", "smoke_test"}
    missing = required - data.keys()
    if missing:
        fail(f"missing fields: {', '.join(sorted(missing))}")
    if data["schema_version"] != 1:
        fail("unsupported schema_version")
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]{0,31}", data["runtime_id"]):
        fail("invalid runtime_id")
    if data["platform"] != {"os": "android-linux", "architecture": "aarch64"}:
        fail("only android-linux/aarch64 packs are accepted in v1")
    if data["libc"] not in ("musl", "glibc") or not data["abi"]:
        fail("libc/abi must be explicit")
    archive = data["archive"]
    if archive.get("format") != "tar.gz":
        fail("archive.format must be tar.gz")
    parsed = urlparse(archive.get("url", ""))
    if parsed.scheme != "https" or not parsed.netloc:
        fail("archive.url must be an absolute HTTPS URL")
    if not isinstance(archive.get("size_bytes"), int) or archive["size_bytes"] < 1:
        fail("archive.size_bytes must be a positive integer")
    if not re.fullmatch(r"[a-f0-9]{64}", archive.get("sha256", "")):
        fail("archive.sha256 must be 64 lowercase hex characters")
    install = data["install"]
    expected_prefix = f"/opt/bisho/runtimes/{data['runtime_id']}/{data['version']}"
    if install.get("prefix") != expected_prefix:
        fail(f"install.prefix must equal {expected_prefix}")
    if not isinstance(install.get("strip_components"), int) or install["strip_components"] < 0:
        fail("install.strip_components must be a non-negative integer")
    execution = data["execution"]
    for key in ("command", "arguments", "extensions", "environment", "required_libraries"):
        if key not in execution:
            fail(f"execution.{key} is required")
    if not execution["command"].startswith(expected_prefix + "/"):
        fail("execution.command must be inside the runtime prefix")
    if not execution["extensions"] or any(not re.fullmatch(r"\.[A-Za-z0-9]+", x) for x in execution["extensions"]):
        fail("execution.extensions must contain file extensions")
    smoke = data["smoke_test"]
    if smoke.get("expected_exit_code") != 0 or not smoke.get("command"):
        fail("smoke_test must declare a command and expected_exit_code=0")
    if not smoke["command"].startswith(expected_prefix + "/"):
        fail("smoke_test.command must be inside the runtime prefix")

def validate_archive(manifest: dict, archive_path: Path) -> None:
    raw = archive_path.read_bytes()
    meta = manifest["archive"]
    if len(raw) != meta["size_bytes"]:
        fail(f"archive size mismatch: expected {meta['size_bytes']}, got {len(raw)}")
    digest = hashlib.sha256(raw).hexdigest()
    if digest != meta["sha256"]:
        fail(f"archive SHA-256 mismatch: {digest}")
    prefix = PurePosixPath(manifest["install"]["prefix"].lstrip("/"))
    strip = manifest["install"]["strip_components"]
    try:
        with tarfile.open(archive_path, "r:gz") as tf:
            for member in tf.getmembers():
                path = PurePosixPath(member.name)
                if path.is_absolute() or ".." in path.parts:
                    fail(f"unsafe archive path: {member.name}")
                if member.isdev() or member.isfifo():
                    fail(f"special file is not allowed: {member.name}")
                parts = path.parts[strip:]
                member_path = PurePosixPath(*parts)
                is_prefix_ancestor = prefix in member_path.parents
                is_inside_prefix = member_path == prefix or prefix in member_path.parents
                is_parent_directory = member.isdir() and member_path in prefix.parents
                if not (is_inside_prefix or is_parent_directory):
                    fail(f"archive member is outside declared prefix: {member.name}")
                if is_parent_directory and not member.isdir():
                    fail(f"non-directory entry is above runtime prefix: {member.name}")
                if member.issym() or member.islnk():
                    link = PurePosixPath(member.linkname)
                    if link.is_absolute():
                        fail(f"absolute archive link: {member.name}")
                    resolved = (path.parent / link) if member.issym() else link
                    stack = []
                    for part in resolved.parts:
                        if part == "..":
                            if not stack:
                                fail(f"link escapes archive root: {member.name}")
                            stack.pop()
                        elif part not in ("", "."):
                            stack.append(part)
                    resolved_path = PurePosixPath(*stack)
                    if resolved_path != prefix and prefix not in resolved_path.parents:
                        fail(f"link escapes declared runtime prefix: {member.name}")
    except (tarfile.TarError, OSError) as exc:
        fail(f"cannot read archive: {exc}")

def main() -> None:
    if len(sys.argv) not in (2, 3):
        fail("usage: validate_manifest.py MANIFEST.json [ARCHIVE.tar.gz]")
    manifest_path = Path(sys.argv[1])
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    validate(data)
    if len(sys.argv) == 3:
        validate_archive(data, Path(sys.argv[2]))
    print(f"OK: {data['runtime_id']} {data['version']} manifest" +
          (" and archive" if len(sys.argv) == 3 else ""))

if __name__ == "__main__":
    main()
