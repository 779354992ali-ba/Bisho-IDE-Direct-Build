#!/bin/sh
set -eu

PROFILE="${1:?usage: build_apk_runtime_pack.sh RUNTIME_ID}"
PROFILES="/work/tools/runtime_packs/runtime-profiles.json"
ALPINE_RELEASE="v3.23"
WORK="/tmp/bisho-runtime-build"
STAGE="/work/dist/runtime-packs/stage"
OUT="/work/dist/runtime-packs"

python3 - "$PROFILES" "$PROFILE" "$ALPINE_RELEASE" <<'PY' > "$WORK.profile"
import json, sys
data=json.load(open(sys.argv[1]))
items=[x for x in data["runtimes"] if x["id"] == sys.argv[2]]
if len(items) != 1: raise SystemExit("unknown runtime profile: "+sys.argv[2])
p=items[0]
if data["alpine_release"] != sys.argv[3]: raise SystemExit("Alpine release mismatch")
print(json.dumps(p))
PY
mkdir -p "$WORK"
PROFILE_JSON=$(cat "$WORK.profile")
ID=$(python3 -c 'import json,sys;print(json.loads(sys.argv[1])["id"])' "$PROFILE_JSON")
VERSION=$(python3 -c 'import json,sys;print(json.loads(sys.argv[1])["version"])' "$PROFILE_JSON")
PREFIX="/opt/bisho/runtimes/$ID/$VERSION"
ROOT="$STAGE$PREFIX"
ARCHIVE="$OUT/$ID-$VERSION-android-linux-aarch64-musl.tar.gz"

case "$(uname -m)" in aarch64|arm64) ;; *) echo "ERROR: native ARM64 runner required" >&2; exit 2;; esac
rm -rf "$ROOT" "$ARCHIVE"
mkdir -p "$ROOT" "$OUT"

echo "[$(date -u +%H:%M:%S)] [${ID}] phase=apk-install-start"
set -- $(python3 -c 'import json,sys;print(" ".join(json.loads(sys.argv[1])["packages"]))' "$PROFILE_JSON")
apk --root "$ROOT" --initdb --keys-dir /etc/apk/keys --no-cache --repositories-file /etc/apk/repositories add "$@"
echo "[$(date -u +%H:%M:%S)] [${ID}] phase=apk-install-complete"

# Elixir ships an official OTP-specific, architecture-independent BEAM bundle.
# Pair it with Alpine's native ARM64/musl Erlang 27 runtime in this same pack.
if [ "$ID" = "elixir" ]; then
  curl --fail --location --retry 4 --retry-all-errors \
    "https://builds.hex.pm/builds/elixir/v1.20.4-otp-27.zip" -o "$WORK/elixir-1.20.4-otp-27.zip"
  mkdir -p "$ROOT/usr/lib/elixir"
  unzip -q "$WORK/elixir-1.20.4-otp-27.zip" -d "$ROOT/usr/lib/elixir"
  test -x "$ROOT/usr/lib/elixir/bin/elixir"
fi

# TypeScript is architecture-independent npm code; install it into the isolated
# runtime prefix while using the ARM64 Node.js package from this same pack.
if [ "$ID" = "typescript" ]; then
  # npm runs inside the staged Alpine root; provide temporary DNS/TLS access
  # without shipping host resolver settings or npm caches in the runtime pack.
  cp /etc/resolv.conf "$ROOT/etc/resolv.conf"
  chroot "$ROOT" /usr/bin/env HOME=/tmp/bisho-npm-home npm_config_cache=/tmp/bisho-npm-cache \
    /usr/bin/npm install --global --prefix / --no-audit --no-fund --ignore-scripts typescript@5.9.3
  rm -f "$ROOT/etc/resolv.conf"
  rm -rf "$ROOT/tmp/bisho-npm-home" "$ROOT/tmp/bisho-npm-cache"
fi
if [ "$ID" = "r" ]; then
  # R needs a writable sticky temporary directory even in a minimal chroot.
  mkdir -p "$ROOT/tmp"
  chmod 1777 "$ROOT/tmp"
  chroot "$ROOT" /usr/bin/env R_HOME=/usr/lib/R TMPDIR=/tmp /usr/bin/Rscript -e 'stopifnot(6*7 == 42); cat("R runtime OK\\n")'
fi

# Capture the exact resolved package versions before removing build-time APK state.
apk --root "$ROOT" info -v | sort > "$OUT/$ID-apk-packages.txt"
# APK's package database and download caches are build-time only; never ship them.
rm -rf "$ROOT/lib/apk" "$ROOT/etc/apk" "$ROOT/var/cache/apk" "$ROOT/var/lib/apk"
mkdir -p "$ROOT/tmp" "$ROOT/proc" "$ROOT/dev"

# Convert absolute links only when their target is contained in this pack root.
python3 - "$ROOT" <<'PYLINKS'
import os, pathlib, sys
root = pathlib.Path(sys.argv[1]).resolve()
for current, dirs, files in os.walk(root, followlinks=False):
    for name in dirs + files:
        item = pathlib.Path(current) / name
        if not item.is_symlink():
            continue
        target = os.readlink(item)
        if target.startswith("/"):
            resolved = root / target.lstrip("/")
            if not (resolved.exists() or resolved.is_symlink()):
                raise SystemExit(f"absolute symlink target is outside runtime pack: {item} -> {target}")
            os.unlink(item)
            os.symlink(os.path.relpath(resolved, item.parent), item)
PYLINKS

COMMAND=$(python3 -c 'import json,sys;print(json.loads(sys.argv[1])["command"])' "$PROFILE_JSON")
# Bind proc/dev only for the build-time smoke test; neither mount enters the archive.
mount --bind /proc "$ROOT/proc"
mount --bind /dev "$ROOT/dev"
trap 'umount "$ROOT/dev" 2>/dev/null || true; umount "$ROOT/proc" 2>/dev/null || true' EXIT

# GHC/runghc resolves its own executable through /proc/self/exe. Run this
# only after proc is bind-mounted into the chroot; the previous early probe
# ran before the mount and failed even though GHC and its libraries were present.
if [ "$ID" = "haskell" ]; then
  mkdir -p "$ROOT/tmp"
  chmod 1777 "$ROOT/tmp"
  chroot "$ROOT" /usr/bin/env LD_LIBRARY_PATH=/usr/lib/ghc-9.8.2/lib/aarch64-linux-ghc-9.8.2 /bin/sh -ec 'printf "main = print (6*7)\\n" > /tmp/bisho-haskell-smoke.hs; runghc /tmp/bisho-haskell-smoke.hs | grep -qx 42'
fi

# Diagnose the Alpine PowerShell launcher and .NET host before smoke execution.
if [ "$ID" = "powershell" ]; then
  echo "===== PowerShell runtime layout ====="
  chroot "$ROOT" /bin/sh -c '
    echo "--- launcher ---"; ls -la /usr/bin/pwsh /usr/lib/powershell /usr/lib/dotnet /usr/lib/dotnet/dotnet 2>&1 || true
    echo "--- shell and identity paths ---"; ls -l /bin/sh /bin/busybox /usr/bin/env /usr/bin/pwsh /usr/lib/powershell/pwsh /etc/passwd /etc/group /etc/os-release /usr/lib/libicuuc.so.76 /usr/lib/libicudata.so.76 /usr/lib/libicui18n.so.76 2>&1 || true
    echo "--- shell link ---"; readlink /bin/sh 2>&1 || true
    echo "--- dotnet host tree ---"; find /usr/lib/dotnet -maxdepth 10 -print 2>&1 || true
    echo "--- matching files ---"; find /usr -maxdepth 10 \( -name pwsh -o -name dotnet -o -name "libhostfxr.so" -o -name "libhostpolicy.so" \) -print 2>&1 || true
    echo "--- PowerShell runtime config ---"; cat /usr/lib/powershell/pwsh.runtimeconfig.json 2>&1 || true
    echo "--- dynamic dependencies ---"; ldd /usr/lib/powershell/pwsh 2>&1 || true
    echo "--- isolated native launcher probe ---"; /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin SHELL=/bin/sh TERM=dumb HOME=/tmp/dotnet-home DOTNET_ROOT=/usr/lib/dotnet DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1 /usr/bin/pwsh -NoLogo -NoProfile -Command "Write-Output (6*7)" 2>&1 || true
  '
  echo "===== PowerShell file-system trace ====="
  strace -f -qq -s 256 -e trace=%file -o "$WORK/pwsh-files.trace" \
    chroot "$ROOT" /usr/bin/env -i \
      PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
      SHELL=/bin/sh TERM=dumb HOME=/tmp/dotnet-home DOTNET_ROOT=/usr/lib/dotnet \
      /usr/bin/pwsh -NoLogo -NoProfile -Command "Write-Output (6*7)" || true
  echo "--- PowerShell missing/denied file probes ---"
  grep -E 'ENOENT|EACCES|EPERM' "$WORK/pwsh-files.trace" | tail -n 120 || true
  echo "===== End PowerShell file-system trace ====="
fi

# Smoke-test in the isolated root, preserving arguments exactly.
echo "[$(date -u +%H:%M:%S)] [${ID}] phase=smoke-test-start"
python3 - "$ROOT" "$COMMAND" "$PROFILE_JSON" <<'PYSMOKE' > "$WORK/smoke.log" 2>&1
import json, subprocess, sys
root, command, raw = sys.argv[1:]
profile = json.loads(raw)
env = dict(profile.get("env", {}))
if profile["id"] == "powershell":
    env.update({"DOTNET_ROOT": "/usr/lib/dotnet", "DOTNET_CLI_HOME": "/tmp/dotnet-home", "HOME": "/tmp/dotnet-home"})
    pathlib = __import__("pathlib").Path
    (pathlib(root) / "tmp/dotnet-home").mkdir(parents=True, exist_ok=True)
# Start from a clean environment: GitHub runner SHELL/PATH values refer to the host,
# not to executables inside this isolated Alpine root.
env.setdefault("PATH", "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
if profile["id"] == "powershell":
    env.setdefault("SHELL", "/bin/sh")
    env.setdefault("TERM", "dumb")
env_args = [f"{key}={value}" for key, value in env.items()]
# Enter the staged root before chroot so all relative paths resolve inside it.
result = subprocess.run(["chroot", root, "/usr/bin/env", "-i", *env_args, command, *profile["args"]], cwd=root)
print("BISHO_SMOKE_EXIT", result.returncode)
raise SystemExit(0)
PYSMOKE
cat "$WORK/smoke.log"
grep -F "BISHO_SMOKE_EXIT 0" "$WORK/smoke.log" >/dev/null || { echo "Runtime smoke test failed"; exit 1; }
if [ "$ID" = "typescript" ]; then
  chroot "$ROOT" /bin/sh -ec 'mkdir -p /tmp/bisho-ts-smoke; printf "const answer: number = 6 * 7; console.log(answer);\\n" > /tmp/bisho-ts-smoke/main.ts; /bin/tsc /tmp/bisho-ts-smoke/main.ts --target ES2020 --outDir /tmp/bisho-ts-smoke/out; /usr/bin/node /tmp/bisho-ts-smoke/out/main.js | grep -qx 42'
fi
if [ "$ID" = "r" ]; then
  chroot "$ROOT" /usr/bin/env R_HOME=/usr/lib/R /bin/sh -ec 'Rscript -e "cat(6*7)" | grep -qx 42'
fi
if [ "$ID" = "haskell" ]; then
  # Alpine's GHC launcher embeds its default libdir. Make that path relocatable
  # while retaining the stock path for build-time chroot smoke tests.
  python3 - "$ROOT" <<'PYGHC'
import os, pathlib, sys
root=pathlib.Path(sys.argv[1])
needle=b"-B/usr/lib/ghc-9.8.2/lib"
replacement=b"-B${BISHO_GHC_LIBDIR:-/usr/lib/ghc-9.8.2/lib}"
for base, dirs, files in os.walk(root):
    for name in files:
        path=pathlib.Path(base)/name
        try:
            target=path.resolve(strict=True) if path.is_symlink() else path
            if not target.is_file() or target.stat().st_size > 1024*1024: continue
            data=target.read_bytes()
            if b"\x00" in data[:256]:
                continue
            if needle in data:
                target.write_bytes(data.replace(needle,replacement))
        except (OSError, RuntimeError):
            continue
PYGHC
fi

umount "$ROOT/dev"
umount "$ROOT/proc"
trap - EXIT
rm -rf "$ROOT/dev" "$ROOT/proc"

# Toolchains such as GHC contain substantial compressible metadata.
# Fast gzip shortens packaging; SHA-256 is still validated below.
if [ -d "$ROOT/usr/share" ]; then
  rm -rf "$ROOT/usr/share/doc" "$ROOT/usr/share/man" "$ROOT/usr/share/info"
fi
echo "[$(date -u +%H:%M:%S)] [${ID}] phase=archive-start"
tar --sort=name --mtime='UTC 2020-01-01' --owner=0 --group=0 --numeric-owner \
  -I 'gzip -1' -cf "$ARCHIVE" -C "$STAGE" "opt/bisho/runtimes/$ID/$VERSION"
echo "[$(date -u +%H:%M:%S)] [${ID}] phase=archive-complete bytes=$(wc -c < "$ARCHIVE")"

python3 - "$PROFILE_JSON" "$PREFIX" "$ARCHIVE" "$OUT" <<'PY'
import hashlib,json,pathlib,sys
p=json.loads(sys.argv[1]); prefix=sys.argv[2]; archive=pathlib.Path(sys.argv[3]); out=pathlib.Path(sys.argv[4])
raw=archive.read_bytes()
env=dict(p.get("env",{}))
env["LD_LIBRARY_PATH"]=prefix+"/usr/lib"
if p["id"] == "r":
 env["R_HOME"]=prefix+"/usr/lib/R"
if p["id"] == "powershell":
 env["DOTNET_ROOT"]=prefix+"/usr/lib/dotnet"
if p["id"] == "haskell":
 env["BISHO_GHC_LIBDIR"]=prefix+"/usr/lib/ghc-9.8.2/lib"
 env["GHC_PACKAGE_PATH"]=prefix+"/usr/lib/ghc-9.8.2/lib/package.conf.d"
if p["id"] == "python":
 env["PYTHONHOME"]=prefix+"/usr"
 env["PYTHONNOUSERSITE"]="1"
 env["PIP_BREAK_SYSTEM_PACKAGES"]="1"
if p["id"] == "go":
 env["GOROOT"]=prefix+"/usr/lib/go"
 env["GOTOOLCHAIN"]="local"
if p["id"] == "java":
 env["JAVA_HOME"]=prefix+"/usr/lib/jvm/java-17-openjdk"
 env["LD_LIBRARY_PATH"] += ":"+prefix+"/usr/lib/jvm/java-17-openjdk/lib/server"
if p["id"] == "dotnet":
 env["DOTNET_ROOT"]=prefix+"/usr/lib/dotnet"
 env["DOTNET_CLI_HOME"]=prefix+"/tmp/dotnet-home"
 env["HOME"]=prefix+"/tmp/dotnet-home"
manifest={
 "schema_version":1,"runtime_id":p["id"],"display_name":p["display_name"],"version":p["version"],
 "platform":{"os":"android-linux","architecture":"aarch64"},"libc":"musl","abi":"alpine-musl-aarch64",
 "archive":{"format":"tar.gz","url":f"https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/runtime-packs-alpine-3.23-{__import__('os').environ.get('GITHUB_SHA','unpublished')}/{archive.name}","size_bytes":len(raw),"sha256":hashlib.sha256(raw).hexdigest()},
 "install":{"prefix":prefix,"strip_components":0},
 "execution":{"command":prefix+p["command"],"arguments":[],"extensions":p["extensions"],"environment":env,"required_libraries":["libc.musl-aarch64.so.1"]},
 "smoke_test":{"command":prefix+p["command"],"arguments":p["args"],"expected_exit_code":0,"timeout_seconds":30},
 "release_notes":"CI-built isolated Alpine 3.23 ARM64/musl runtime. Device PRoot validation is still required."
}
(out/f"runtime-manifest-{p['id']}.json").write_text(json.dumps(manifest,indent=2)+"\n")
print(f"PACK_READY {p['id']} {p['version']} {len(raw)} bytes sha256={hashlib.sha256(raw).hexdigest()}")
PY
python3 /work/tools/runtime_packs/validate_manifest.py "$OUT/runtime-manifest-$ID.json" "$ARCHIVE"
