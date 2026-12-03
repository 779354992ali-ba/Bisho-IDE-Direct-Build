#!/bin/sh
set -eu
VERSION=7.5.4
ID=powershell
PREFIX="/opt/bisho/runtimes/${ID}/${VERSION}"
WORK="/tmp/bisho-powershell-build"
OUT="/work/dist/runtime-packs"
ROOT="/work/dist/runtime-packs/stage${PREFIX}"
case "$(uname -m)" in aarch64|arm64) ;; *) echo "ERROR: native ARM64 runner required" >&2; exit 2;; esac
rm -rf "$WORK" "$ROOT"
mkdir -p "$WORK" "$ROOT" "$OUT"
apk add --no-cache python3 tar
printf '%s\n' 'https://dl-cdn.alpinelinux.org/alpine/v3.22/main' 'https://dl-cdn.alpinelinux.org/alpine/v3.22/community' > "$WORK/repositories"
apk --root "$ROOT" --initdb --keys-dir /etc/apk/keys --no-cache --repositories-file "$WORK/repositories" add busybox powershell=7.5.4-r0
apk --root "$ROOT" info -v | sort > "$OUT/powershell-apk-packages.txt"
rm -rf "$ROOT/lib/apk" "$ROOT/etc/apk" "$ROOT/var/cache/apk" "$ROOT/var/lib/apk"
mkdir -p "$ROOT/proc" "$ROOT/dev"
python3 - "$ROOT" <<'PYLINKS'
import os,pathlib,sys
root=pathlib.Path(sys.argv[1]).resolve()
for current,dirs,files in os.walk(root,followlinks=False):
 for name in dirs+files:
  item=pathlib.Path(current)/name
  if item.is_symlink():
   target=os.readlink(item)
   if target.startswith("/"):
    resolved=root/target.lstrip("/")
    if not (resolved.exists() or resolved.is_symlink()):
     raise SystemExit(f"absolute link escapes PowerShell pack: {item} -> {target}")
    os.unlink(item); os.symlink(os.path.relpath(resolved,item.parent),item)
PYLINKS
mount --bind /proc "$ROOT/proc"
mount --bind /dev "$ROOT/dev"
trap 'umount "$ROOT/dev" 2>/dev/null || true; umount "$ROOT/proc" 2>/dev/null || true' EXIT
chroot "$ROOT" /usr/bin/env DOTNET_ROOT=/usr/lib/dotnet LD_LIBRARY_PATH=/usr/lib /usr/bin/pwsh -NoLogo -NoProfile -Command '$PSVersionTable.PSVersion.ToString()' > "$WORK/smoke.log" 2>&1
cat "$WORK/smoke.log"
grep -F "$VERSION" "$WORK/smoke.log" >/dev/null
umount "$ROOT/dev"; umount "$ROOT/proc"; trap - EXIT
rm -rf "$ROOT/dev" "$ROOT/proc"
ARCHIVE="$OUT/powershell-${VERSION}-android-linux-aarch64-musl.tar.gz"
tar --sort=name --mtime='UTC 2020-01-01' --owner=0 --group=0 --numeric-owner -czf "$ARCHIVE" -C /work/dist/runtime-packs/stage "opt/bisho/runtimes/powershell/${VERSION}"
python3 - "$ARCHIVE" "$OUT" "$VERSION" <<'PY'
import hashlib,json,pathlib,sys,os
archive=pathlib.Path(sys.argv[1]); out=pathlib.Path(sys.argv[2]); version=sys.argv[3]
raw=archive.read_bytes(); prefix=f"/opt/bisho/runtimes/powershell/{version}"
manifest={
 "schema_version":1,"runtime_id":"powershell","display_name":"PowerShell","version":version,
 "platform":{"os":"android-linux","architecture":"aarch64"},"libc":"musl","abi":"alpine-musl-aarch64",
 "archive":{"format":"tar.gz","url":f"https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/runtime-packs-alpine-3.23-{os.environ.get('GITHUB_SHA','unpublished')}/{archive.name}","size_bytes":len(raw),"sha256":hashlib.sha256(raw).hexdigest()},
 "install":{"prefix":prefix,"strip_components":0},
 "execution":{"command":prefix+"/usr/bin/pwsh","arguments":[],"extensions":[".ps1"],"environment":{"DOTNET_ROOT":prefix+"/usr/lib/dotnet","LD_LIBRARY_PATH":prefix+"/usr/lib"},"required_libraries":["libc.musl-aarch64.so.1"]},
 "smoke_test":{"command":prefix+"/usr/bin/pwsh","arguments":["-NoLogo","-NoProfile","-Command","$PSVersionTable.PSVersion.ToString()"],"expected_exit_code":0,"timeout_seconds":45},
 "release_notes":"PowerShell 7.5.4 with its .NET 9 runtime from Alpine 3.22 ARM64 packages; device compatibility with the Alpine 3.23 PRoot base requires testing."
}
(out/"runtime-manifest-powershell.json").write_text(json.dumps(manifest,indent=2)+"\n")
print("PACK_READY powershell",len(raw),hashlib.sha256(raw).hexdigest())
PY
python3 /work/tools/runtime_packs/validate_manifest.py "$OUT/runtime-manifest-powershell.json" "$ARCHIVE"
