#!/bin/sh
set -eu
VERSION=2.5.0
SOURCE_URL="https://github.com/JetBrains/kotlin/releases/download/v${VERSION}/kotlin-compiler-${VERSION}.zip"
SOURCE_SHA256="eed3e0c994d7588d27f74e80c5623a97118006d78ed2c5bb756af97903815a27"
ID=kotlin
PREFIX="/opt/bisho/runtimes/${ID}/${VERSION}"
WORK="/tmp/bisho-kotlin-build"
OUT="/work/dist/runtime-packs"
ROOT="/work/dist/runtime-packs/stage${PREFIX}"
case "$(uname -m)" in aarch64|arm64) ;; *) echo "ERROR: native ARM64 runner required" >&2; exit 2;; esac
rm -rf "$WORK" "$ROOT"
mkdir -p "$WORK" "$ROOT" "$OUT"
apk add --no-cache curl unzip python3 tar
apk --root "$ROOT" --initdb --keys-dir /etc/apk/keys --no-cache --repositories-file /etc/apk/repositories add busybox bash openjdk17-jdk
curl --fail --location --retry 3 "$SOURCE_URL" -o "$WORK/kotlin.zip"
echo "$SOURCE_SHA256  $WORK/kotlin.zip" | sha256sum -c -
mkdir -p "$WORK/unpacked"
unzip -q "$WORK/kotlin.zip" -d "$WORK/unpacked"
test -x "$WORK/unpacked/kotlinc/bin/kotlinc"
cp -a "$WORK/unpacked/kotlinc" "$ROOT/kotlinc"
apk --root "$ROOT" info -v | sort > "$OUT/kotlin-apk-packages.txt"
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
     raise SystemExit(f"absolute link escapes Kotlin pack: {item} -> {target}")
    os.unlink(item); os.symlink(os.path.relpath(resolved,item.parent),item)
PYLINKS
mount --bind /proc "$ROOT/proc"
mount --bind /dev "$ROOT/dev"
trap 'umount "$ROOT/dev" 2>/dev/null || true; umount "$ROOT/proc" 2>/dev/null || true' EXIT
chroot "$ROOT" /usr/bin/env JAVA_HOME=/usr/lib/jvm/java-17-openjdk KOTLIN_HOME=/kotlinc PATH=/usr/bin:/bin:/kotlinc/bin LD_LIBRARY_PATH=/usr/lib:/usr/lib/jvm/java-17-openjdk/lib/server /kotlinc/bin/kotlinc -version > "$WORK/smoke.log" 2>&1
cat "$WORK/smoke.log"
grep -F "kotlinc-jvm ${VERSION}" "$WORK/smoke.log" >/dev/null
umount "$ROOT/dev"; umount "$ROOT/proc"; trap - EXIT
rm -rf "$ROOT/dev" "$ROOT/proc"
ARCHIVE="$OUT/kotlin-${VERSION}-android-linux-aarch64-musl.tar.gz"
tar --sort=name --mtime='UTC 2020-01-01' --owner=0 --group=0 --numeric-owner -czf "$ARCHIVE" -C /work/dist/runtime-packs/stage "opt/bisho/runtimes/kotlin/${VERSION}"
python3 - "$ARCHIVE" "$OUT" "$VERSION" <<'PY'
import hashlib,json,pathlib,sys,os
archive=pathlib.Path(sys.argv[1]); out=pathlib.Path(sys.argv[2]); version=sys.argv[3]
raw=archive.read_bytes(); prefix=f"/opt/bisho/runtimes/kotlin/{version}"
manifest={
 "schema_version":1,"runtime_id":"kotlin","display_name":"Kotlin Compiler","version":version,
 "platform":{"os":"android-linux","architecture":"aarch64"},"libc":"musl","abi":"alpine-musl-aarch64",
 "archive":{"format":"tar.gz","url":f"https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/runtime-packs-alpine-3.23-{os.environ.get('GITHUB_SHA','unpublished')}/{archive.name}","size_bytes":len(raw),"sha256":hashlib.sha256(raw).hexdigest()},
 "install":{"prefix":prefix,"strip_components":0},
 "execution":{"command":prefix+"/kotlinc/bin/kotlinc","arguments":[],"extensions":[".kt"],"environment":{"JAVA_HOME":prefix+"/usr/lib/jvm/java-17-openjdk","KOTLIN_HOME":prefix+"/kotlinc","LD_LIBRARY_PATH":prefix+"/usr/lib:"+prefix+"/usr/lib/jvm/java-17-openjdk/lib/server"},"required_libraries":["libc.musl-aarch64.so.1"]},
 "smoke_test":{"command":prefix+"/kotlinc/bin/kotlinc","arguments":["-version"],"expected_exit_code":0,"timeout_seconds":60},
 "release_notes":"Kotlin/JVM compiler 2.5.0 with an isolated OpenJDK 17 toolchain, native ARM64 Alpine/musl."
}
(out/"runtime-manifest-kotlin.json").write_text(json.dumps(manifest,indent=2)+"\n")
print("PACK_READY kotlin",len(raw),hashlib.sha256(raw).hexdigest())
PY
python3 /work/tools/runtime_packs/validate_manifest.py "$OUT/runtime-manifest-kotlin.json" "$ARCHIVE"
