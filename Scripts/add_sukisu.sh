#!/usr/bin/env bash
# Integrate SukiSU Nova into the kernel tree from the local cache.
#
# SukiSU's setup.sh clones/updates its repository and then links kernel/ into
# drivers/kernelsu. The cache has already been synced by build.sh, so this
# script only performs the local steps.
#
# The kernel sources are copied instead of symlinked so that SukiSU's
# build-time `git fetch --unshallow` and release-API lookups can be made
# offline-safe without modifying the cached checkout. The version strings are
# injected from the cached commit instead.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/cache.sh"

: "${KERNEL_DIR:?}" "${SUKISU_DIR:?}" "${SUKISU_SHA:?}"

SUKISU_REF="${SUKISU_REF:-builtin-new}"

if [ ! -d "$SUKISU_DIR/kernel" ]; then
  die "SukiSU kernel directory not found: $SUKISU_DIR/kernel"
fi

actual=$(git -C "$SUKISU_DIR" rev-parse HEAD)
if [ "$actual" != "$SUKISU_SHA" ]; then
  die "SukiSU checkout is $actual, expected $SUKISU_SHA"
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

# Replace any previous link/directory left by an earlier build. A copy keeps
# the cache read-only and lets us patch upstream's network-dependent version
# discovery below.
if [ -L "$KSU_DST" ] || [ -e "$KSU_DST" ]; then
  rm -rf "$KSU_DST"
fi
mkdir -p "$KSU_DST"
cp -a "$SUKISU_DIR/kernel/." "$KSU_DST/"

if [ -f "$KSU_DST/Kbuild" ]; then
  SUKISU_BUILD_FILE="$KSU_DST/Kbuild"
elif [ -f "$KSU_DST/Makefile" ]; then
  SUKISU_BUILD_FILE="$KSU_DST/Makefile"
else
  die "Neither Kbuild nor Makefile found in $KSU_DST"
fi

short_sha=$(git -C "$SUKISU_DIR" rev-parse --short=8 HEAD)
tag=$(git -C "$SUKISU_DIR" describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null \
  | sed 's/^v//' || true)
[ -n "$tag" ] || tag=3.0.0
version_full="v${tag}-${short_sha}@${SUKISU_REF}"

# main uses Kbuild and the 30000+count+996 scheme; builtin-new uses a unity
# Makefile and the 30000+count-4001 scheme. A fixed, valid version code keeps
# offline builds deterministic; the full version still identifies the commit.
if [ "$(basename "$SUKISU_BUILD_FILE")" = "Kbuild" ]; then
  version_code=30996
else
  version_code=41000
fi

python3 - "$SUKISU_BUILD_FILE" "$tag" "$version_code" "$version_full" <<'PY'
import re
import sys

path, tag, version_code, version_full = sys.argv[1:5]
with open(path, encoding="utf-8") as handle:
    lines = handle.readlines()

replacements = {
    "KSU_RELEASE_VER": tag,
    "KSU_GITHUB_VER": tag,
    "RELEASE_COMMITS": "0",
    "GITHUB_COMMITS": "0",
    "KSU_VERSION": version_code,
    # Unquoted: upstream's CFLAGS adds escaped quotes around this value.
    "KSU_VERSION_FULL": version_full,
}

out = []
seen = set()
for raw in lines:
    line = raw.rstrip("\n")
    newline = "\n" if raw.endswith("\n") else ""

    # SukiSU fetches full history while make parses the file. The cache is a
    # shallow clone on purpose, so drop this network operation.
    if "fetch --unshallow" in line:
        continue

    match = re.match(r"^(\s*)([A-Z0-9_]+)\s*:=", line)
    if match and match.group(2) in replacements:
        name = match.group(2)
        out.append("%s := %s%s" % (name, replacements[name], newline))
        seen.add(name)
        continue

    out.append(raw)

required = {"KSU_VERSION", "KSU_VERSION_FULL"}
tag_vars = {"KSU_RELEASE_VER", "KSU_GITHUB_VER"}
count_vars = {"RELEASE_COMMITS", "GITHUB_COMMITS"}
if not required.issubset(seen) or not (tag_vars & seen) or not (count_vars & seen):
    sys.stderr.write(
        "add_sukisu.sh: unexpected SukiSU build file layout in %s\n" % path
    )
    sys.exit(1)

with open(path, "w", encoding="utf-8") as handle:
    handle.writelines(out)
PY

grep -q "kernelsu" "$DRIVER_MAKEFILE" \
  || printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$DRIVER_MAKEFILE"

grep -q 'source "drivers/kernelsu/Kconfig"' "$DRIVER_KCONFIG" \
  || sed -i '/endmenu/i source "drivers/kernelsu/Kconfig"' "$DRIVER_KCONFIG"

# SukiSU's Kconfig selects KALLSYMS and KALLSYMS_ALL for KPM. Those options are
# a non-GKI concern; this kernel is GKI and already ships its own kallsyms
# configuration, so drop the selects unless the build explicitly opts in.
if is_true "${KPM_SUPPORT:-false}" && ! is_true "${KPM_KALLSYMS_ALL:-false}"; then
  python3 - "$KSU_DST/Kconfig" <<'PY'
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as handle:
    lines = handle.readlines()

out = []
in_kpm = False
removed = 0
for line in lines:
    stripped = line.strip()
    if line.startswith("config "):
        in_kpm = stripped == "config KPM"
    if in_kpm and stripped in ("select KALLSYMS", "select KALLSYMS_ALL"):
        removed += 1
        continue
    out.append(line)

if removed:
    with open(path, "w", encoding="utf-8") as handle:
        handle.writelines(out)
    sys.stderr.write(
        "add_sukisu.sh: KPM: left kallsyms to the GKI defconfig "
        "(removed %d select line(s); set KPM_KALLSYMS_ALL=true for non-GKI)\n"
        % removed
    )
PY
fi

if is_true "${SUSFS_SUPPORT:-false}" && ! grep -q '^config KSU_SUSFS$' "$KSU_DST/Kconfig"; then
  die "SukiSU ref '$SUKISU_REF' has no CONFIG_KSU_SUSFS; use SUKISU_REF=builtin-new or SUSFS_SUPPORT=false"
fi

if is_true "${KPM_SUPPORT:-false}" && ! grep -q '^config KPM$' "$KSU_DST/Kconfig"; then
  die "SukiSU ref '$SUKISU_REF' has no CONFIG_KPM; set SUKISU_REF to a ref with KPM support"
fi

if ! is_true "${SUSFS_SUPPORT:-false}" && grep -q '^config KSU_HACK_ARM64_BRANCH_LINK$' "$KSU_DST/Kconfig"; then
  log "SukiSU builtin ref without SUSFS: using the ARM64 branch-link hook"
fi

log "SukiSU $SUKISU_REF at ${SUKISU_SHA:0:12} copied into $KSU_DST"
