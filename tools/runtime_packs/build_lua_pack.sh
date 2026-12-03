#!/bin/sh
set -eu

VERSION=5.4.8
SOURCE_URL="https://www.lua.org/ftp/lua-${VERSION}.tar.gz"
SOURCE_SHA256="4f18ddae154e793e46eeab727c59ef1c0c0c2b744e7b94219710d76f530629ae"
PREFIX="/opt/bisho/runtimes/lua/${VERSION}"
WORK="/tmp/bisho-lua-build"
OUT="/work/dist/runtime-packs"

case "$(uname -m)" in
  aarch64|arm64) ;;
  *) echo "ERROR: Lua pack must be built on native ARM64; got $(uname -m)" >&2; exit 2 ;;
esac

apk add --no-cache build-base curl python3 tar
rm -rf "$WORK" /work/stage "$OUT"
mkdir -p "$WORK" /work/stage "$OUT"

curl --fail --location --retry 3 "$SOURCE_URL" -o "$WORK/lua.tar.gz"
echo "$SOURCE_SHA256  $WORK/lua.tar.gz" | sha256sum -c -
tar -xzf "$WORK/lua.tar.gz" -C "$WORK"
make -C "$WORK/lua-${VERSION}" posix MYCFLAGS="-DLUA_USE_POSIX" MYLIBS="-ldl"
make -C "$WORK/lua-${VERSION}" install INSTALL_TOP="/work/stage$PREFIX"

test -x "/work/stage$PREFIX/bin/lua"
test -x "/work/stage$PREFIX/bin/luac"
"/work/stage$PREFIX/bin/lua" -e 'assert(_VERSION == "Lua 5.4"); print("BISHO_LUA_SMOKE_OK")' | grep -Fx BISHO_LUA_SMOKE_OK
"/work/stage$PREFIX/bin/lua" -e 'local x = 6 * 7; assert(x == 42); print("BISHO_LUA_MATH_OK")' | grep -Fx BISHO_LUA_MATH_OK

tar --sort=name --mtime='UTC 2020-01-01' --owner=0 --group=0 --numeric-owner \
  -czf "$OUT/lua-${VERSION}-android-linux-aarch64-musl.tar.gz" -C /work/stage opt

python3 - "$OUT" "$VERSION" <<'PY'
import hashlib, json, pathlib, sys
out = pathlib.Path(sys.argv[1])
version = sys.argv[2]
archive = out / f"lua-{version}-android-linux-aarch64-musl.tar.gz"
raw = archive.read_bytes()
prefix = f"/opt/bisho/runtimes/lua/{version}"
manifest = {
  "schema_version": 1,
  "runtime_id": "lua",
  "display_name": "Lua",
  "version": version,
  "platform": {"os": "android-linux", "architecture": "aarch64"},
  "libc": "musl",
  "abi": "alpine-musl-aarch64",
  "archive": {
    "format": "tar.gz",
    "url": f"https://github.com/779354992ali-ba/Bisho-IDE-Direct-Build/releases/download/runtime-packs-alpine-3.23-{__import__('os').environ.get('GITHUB_SHA','unpublished')}/{archive.name}",
    "size_bytes": len(raw),
    "sha256": hashlib.sha256(raw).hexdigest()
  },
  "install": {"prefix": prefix, "strip_components": 0},
  "execution": {
    "command": f"{prefix}/bin/lua",
    "arguments": [],
    "extensions": [".lua"],
    "environment": {
      "LUA_PATH": f"{prefix}/share/lua/5.4/?.lua;{prefix}/share/lua/5.4/?/init.lua;;",
      "LUA_CPATH": f"{prefix}/lib/lua/5.4/?.so;;"
    },
    "required_libraries": ["libc.musl-aarch64.so.1"]
  },
  "smoke_test": {
    "command": f"{prefix}/bin/lua",
    "arguments": ["-e", "assert(_VERSION == 'Lua 5.4'); print('BISHO_RUNTIME_OK')"],
    "expected_exit_code": 0,
    "timeout_seconds": 15
  },
  "release_notes": "Built from the official Lua source archive with its published SHA-256 verified; native ARM64 Alpine/musl."
}
(out / "runtime-manifest-lua.json").write_text(json.dumps(manifest, indent=2) + "\n")
print(f"Created {archive} ({len(raw)} bytes)")
print(f"SHA-256: {hashlib.sha256(raw).hexdigest()}")
PY
