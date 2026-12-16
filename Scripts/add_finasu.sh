#!/usr/bin/env bash
# Integrate FinaSU into the kernel tree from the local cache, built into the
# kernel image (CONFIG_KSU=y) instead of as a loadable module.
#
# FinaSU's setup.sh clones/updates its repository and then links kernel/ into
# drivers/kernelsu. The cache has already been synced by build.sh, so this
# script only performs the local steps plus one depth fix-up: a shallow cache
# is unshallowed before the version code is computed.
#
# The kernel sources are copied instead of symlinked so that the cached
# checkout stays pristine and the version strings can be injected from the
# cached commit (the copy has no .git of its own, so FinaSU's own git-based
# version discovery cannot run).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/cache.sh"

: "${KERNEL_DIR:?}" "${FINASU_DIR:?}" "${FINASU_SHA:?}"

FINASU_REF="${FINASU_REF:-dev}"

# Only the SUSFS Inline backend needs the kernel's dead CONFIG_KSU_MANUAL_HOOK
# call sites removed; its static check rejects those references. Tracepoint
# does not need that source change, so leave the tree untouched for it.
HOOK_BACKEND="${KSU_HOOK_BACKEND:-auto}"
HOOK_BACKEND="${HOOK_BACKEND,,}"
HOOK_BACKEND="${HOOK_BACKEND//-/_}"
if [ "$HOOK_BACKEND" = "auto" ]; then
  if is_true "${SUSFS_SUPPORT:-false}"; then
    HOOK_BACKEND="susfs_inline"
  else
    HOOK_BACKEND="tracepoint"
  fi
fi

if [ ! -d "$FINASU_DIR/kernel" ]; then
  die "FinaSU kernel directory not found: $FINASU_DIR/kernel"
fi

actual=$(git -C "$FINASU_DIR" rev-parse HEAD)
if [ "$actual" != "$FINASU_SHA" ]; then
  die "FinaSU checkout is $actual, expected $FINASU_SHA"
fi

# FinaSU is built in, and its Kbuild refuses a built-in build without
# CONFIG_KALLSYMS_ALL. build.sh enables it by default; fail early with a clear
# message instead of a confusing Kbuild error when it was turned off.
if ! is_true "${KALLSYMS_ALL:-true}"; then
  die "FinaSU built-in requires KALLSYMS_ALL=true (CONFIG_KALLSYMS_ALL=y)"
fi

cd "$KERNEL_DIR"

if [ -d common/drivers ]; then
  DRIVER_DIR=common/drivers
elif [ -d drivers ]; then
  DRIVER_DIR=drivers
else
  die "drivers/ directory not found in $KERNEL_DIR"
fi

DRIVER_MAKEFILE="$DRIVER_DIR/Makefile"
DRIVER_KCONFIG="$DRIVER_DIR/Kconfig"
KSU_DST="$DRIVER_DIR/kernelsu"

# Replace any previous link/directory left by an earlier build.
if [ -L "$KSU_DST" ] || [ -e "$KSU_DST" ]; then
  rm -rf "$KSU_DST"
fi
mkdir -p "$KSU_DST"
cp -a "$FINASU_DIR/kernel/." "$KSU_DST/"

# FinaSU keeps its uapi headers in a top-level uapi/ directory and links
# kernel/include/uapi -> ../../uapi. Upstream symlinks the whole kernel/ dir
# (so the link resolves against the checkout), but this copy lives inside the
# kernel tree, where that relative target is wrong. Replace the link with a
# real copy so `#include "uapi/app_profile.h"` resolves.
if [ -L "$KSU_DST/include/uapi" ] || [ -e "$KSU_DST/include/uapi" ]; then
  rm -rf "$KSU_DST/include/uapi"
fi
if [ -d "$FINASU_DIR/uapi" ]; then
  mkdir -p "$KSU_DST/include/uapi"
  cp -a "$FINASU_DIR/uapi/." "$KSU_DST/include/uapi/"
else
  die "FinaSU uapi directory not found: $FINASU_DIR/uapi"
fi

if [ -f "$KSU_DST/Kbuild" ]; then
  FINASU_BUILD_FILE="$KSU_DST/Kbuild"
elif [ -f "$KSU_DST/Makefile" ]; then
  FINASU_BUILD_FILE="$KSU_DST/Makefile"
else
  die "Neither Kbuild nor Makefile found in $KSU_DST"
fi

# Mirror FinaSU's own version scheme: 30000 + commit count. FinaSU's Kbuild
# runs `git fetch --unshallow` before counting because a shallow clone reports
# a single commit (and therefore a bogus 30001). The cache clone is shallow by
# design, so restore the full history first; without it the version code and
# `git describe` tag are both wrong. Offline builds keep the cached count.
if [ "$(git -C "$FINASU_DIR" rev-parse --is-shallow-repository 2>/dev/null || true)" = true ]; then
  if is_true "${OFFLINE:-false}"; then
    warn "finasu: shallow cache and OFFLINE=true; version code will be undercounted"
  else
    log "  finasu: fetching full history for the version code"
    if ! git -C "$FINASU_DIR" fetch --unshallow --tags --quiet origin 2>/dev/null; then
      warn "finasu: could not fetch full history; version code will be undercounted"
    fi
  fi
fi

short_sha=$(git -C "$FINASU_DIR" rev-parse --short=8 HEAD)
commit_count=$(git -C "$FINASU_DIR" rev-list --count HEAD)
tag=$(git -C "$FINASU_DIR" describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null \
  | sed 's/^v//' || true)
[ -n "$tag" ] || tag=0.0.0
version_code=$((30000 + commit_count))
version_full="v${tag}-${short_sha}@${FINASU_REF}"

# FinaSU only treats a manager app as installed when the manager APK's signing
# certificate matches a key compiled into the kernel. Copying the driver does
# not carry FinaSU's manager keystore, so without a key the manager reports
# "not installed" (root still works from the persisted allowlist). Default to
# the official FinaSU release key; set FINASU_MANAGER_APK to derive it from an
# APK, or override FINASU_MANAGER_SIZE/FINASU_MANAGER_HASH directly.
FINASU_MANAGER_SIZE="${FINASU_MANAGER_SIZE:-0x2cc}"
FINASU_MANAGER_HASH="${FINASU_MANAGER_HASH:-2d89b50aaf1db013c2b6738f973f48b62ea21a3a8d7216bfec3521065d448458}"
if [ -n "${FINASU_MANAGER_APK:-}" ]; then
  [ -f "$FINASU_MANAGER_APK" ] || die "FINASU_MANAGER_APK not found: $FINASU_MANAGER_APK"
  derived=$(python3 - "$FINASU_MANAGER_APK" <<'PY'
import hashlib
import struct
import sys

path = sys.argv[1]
data = open(path, "rb").read()
magic = b"APK Sig Block 42"
magic_off = data.find(magic)
if magic_off < 0:
    sys.exit("FINASU_MANAGER_APK: no APK signing block (v2+ signing required)")
block_size = struct.unpack("<Q", data[magic_off - 8:magic_off])[0]
pos = magic_off + 8 - block_size + 8
end = magic_off - 8
v2 = None
while pos < end:
    length = struct.unpack("<Q", data[pos:pos + 8])[0]
    pos += 8
    pair_id = struct.unpack("<I", data[pos:pos + 4])[0]
    pos += 4
    value = data[pos:pos + length - 4]
    pos += length
    if pair_id == 0x7109871A:
        v2 = value
if v2 is None:
    sys.exit("FINASU_MANAGER_APK: no v2 signature block")


def length_prefixed(buf, off):
    size = struct.unpack("<I", buf[off:off + 4])[0]
    off += 4
    return buf[off:off + size], off + size


signers, _ = length_prefixed(v2, 0)
signer, _ = length_prefixed(signers, 0)
signed, _ = length_prefixed(signer, 0)
_digests, off = length_prefixed(signed, 0)
certs, _ = length_prefixed(signed, off)
cert, _ = length_prefixed(certs, 0)
print("0x%x" % len(cert))
print(hashlib.sha256(cert).hexdigest())
PY
)
  FINASU_MANAGER_SIZE=$(printf '%s\n' "$derived" | sed -n '1p')
  FINASU_MANAGER_HASH=$(printf '%s\n' "$derived" | sed -n '2p')
  [ -n "$FINASU_MANAGER_SIZE" ] && [ -n "$FINASU_MANAGER_HASH" ] \
    || die "failed to derive a manager signature from $FINASU_MANAGER_APK"
fi

python3 - "$FINASU_BUILD_FILE" "$version_code" "$version_full" "$FINASU_MANAGER_SIZE" "$FINASU_MANAGER_HASH" <<'PY'
import sys

path, version_code, version_full, manager_size, manager_hash = sys.argv[1:6]
version_code = int(version_code)
with open(path, encoding="utf-8") as handle:
    text = handle.read()

# FinaSU's Kbuild computes KSU_VERSION / KSU_VERSION_FULL from git when the
# driver tree is its own git repository. The copied driver lives inside the
# kernel tree, so that branch is skipped and the no-git fallback is used.
# Replace those fallback values with the cached commit's real version.
version_line = "ccflags-y += -DKSU_VERSION=16"
full_line = "KSU_VERSION_FULL := v0.0.0-00000000@unknown"

missing = [line for line in (version_line, full_line) if line not in text]
if missing:
    sys.stderr.write(
        "add_finasu.sh: unexpected FinaSU Kbuild layout in %s; missing: %s\n"
        % (path, " | ".join(missing))
    )
    sys.exit(1)

text = text.replace(version_line, "ccflags-y += -DKSU_VERSION=%d" % version_code, 1)
text = text.replace(full_line, "KSU_VERSION_FULL := %s" % version_full, 1)

# Compile the manager's signing certificate into the trusted second slot, the
# same way FinaSU's own build.sh does, so the official manager is recognised
# as the manager ("Working") instead of "Not installed". SECOND_SIGNATURE_RELEASE
# keeps the kernel from advertising itself as a PR build.
anchor = "ifdef KSU_EXPECTED_SIZE2"
if anchor not in text:
    sys.stderr.write(
        "add_finasu.sh: unexpected FinaSU Kbuild layout in %s; missing manager-signature anchor\n"
        % path
    )
    sys.exit(1)

inject = (
    "# Injected by SukiPong: trust the FinaSU manager signing certificate.\n"
    "KSU_EXPECTED_SIZE2 := %s\n"
    "KSU_EXPECTED_HASH2 := %s\n"
    "KSU_SECOND_SIGNATURE_RELEASE := 1\n\n" % (manager_size, manager_hash)
)
text = text.replace(anchor, inject + anchor, 1)

with open(path, "w", encoding="utf-8") as handle:
    handle.write(text)
PY

grep -q "kernelsu" "$DRIVER_MAKEFILE" \
  || printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$DRIVER_MAKEFILE"

grep -q 'source "drivers/kernelsu/Kconfig"' "$DRIVER_KCONFIG" \
  || sed -i '/endmenu/i source "drivers/kernelsu/Kconfig"' "$DRIVER_KCONFIG"

# FinaSU uses the Tracepoint or SUSFS Inline backend, never the kernel's
# CONFIG_KSU_MANUAL_HOOK call sites. The SUSFS Inline hook-site check rejects
# files that still contain those blocks, and they are only dead code for
# FinaSU anyway. Strip them so SUSFS applies to a clean function layout and
# the inline backend check passes. The Tracepoint backend keeps the original
# source; there is no reason to rewrite it for a dead code path.
if [ "$HOOK_BACKEND" = "susfs_inline" ]; then
python3 - <<'PY'
import pathlib
import sys

files = (
    "drivers/input/input.c",
    "fs/exec.c",
    "fs/open.c",
    "fs/read_write.c",
    "fs/stat.c",
    "kernel/reboot.c",
    "kernel/sys.c",
)
removed = 0
for rel in files:
    path = pathlib.Path(rel)
    if not path.is_file():
        continue
    lines = path.read_text(encoding="utf-8", errors="surrogateescape").splitlines(keepends=True)
    out = []
    i = 0
    changed = False
    while i < len(lines):
        if lines[i].strip() == "#ifdef CONFIG_KSU_MANUAL_HOOK":
            depth = 1
            i += 1
            while i < len(lines) and depth:
                stripped = lines[i].strip()
                if stripped.startswith("#if"):
                    depth += 1
                elif stripped.startswith("#endif"):
                    depth -= 1
                i += 1
            removed += 1
            changed = True
            # Avoid leaving double blank lines where the block was removed.
            if out and not out[-1].strip() and i < len(lines) and not lines[i].strip():
                i += 1
            continue
        out.append(lines[i])
        i += 1
    if changed:
        path.write_text("".join(out), encoding="utf-8", errors="surrogateescape")

if removed:
    sys.stderr.write(
        "add_finasu.sh: stripped %d CONFIG_KSU_MANUAL_HOOK block(s) from kernel source\n"
        % removed
    )
PY
fi

log "FinaSU $FINASU_REF at ${FINASU_SHA:0:12} copied into $KSU_DST (built-in, manager key ${FINASU_MANAGER_SIZE})"