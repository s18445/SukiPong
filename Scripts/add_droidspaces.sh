#!/usr/bin/env bash
# Apply Droidspaces support to the kernel (GKI procedure).
#
# Droidspaces (https://github.com/ravindu644/DroidSpaces) runs Linux distros
# directly on Android GKI kernels. Enabling its config options (merged by
# Scripts/build_kernel.sh when DROIDSPACES_SUPPORT=true) changes struct
# layouts, so this script first applies the kABI fixes from
# ravindu644/Droidspaces-OSS.
#
# Patches are downloaded once per pinned commit into .cache/patches and are
# never re-downloaded unless DROIDSPACES_REF changes.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/cache.sh"

: "${KERNEL_DIR:?}" "${CACHE_DIR:?}" "${DROIDSPACES_SHA:?}"
# Empty means the repository's default branch; only the resolved SHA matters.
DROIDSPACES_REF="${DROIDSPACES_REF:-}"

DROIDSPACES_SYSVIPC_PATCH="${DROIDSPACES_SYSVIPC_PATCH:-001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch}"
[[ "$DROIDSPACES_SYSVIPC_PATCH" =~ ^[A-Za-z0-9._-]+\.patch$ ]] \
    || die "Invalid DROIDSPACES_SYSVIPC_PATCH: $DROIDSPACES_SYSVIPC_PATCH"

DS_BASE="https://raw.githubusercontent.com/ravindu644/Droidspaces-OSS/${DROIDSPACES_SHA}/Documentation/resources/kernel-patches/GKI"

cd "$KERNEL_DIR"

kmaj=$(sed -n 's/^VERSION *= *\([0-9]*\).*/\1/p'    Makefile | head -n1)
kmin=$(sed -n 's/^PATCHLEVEL *= *\([0-9]*\).*/\1/p' Makefile | head -n1)
[ -n "$kmaj" ] && [ -n "$kmin" ] \
    || die "Cannot read kernel version from $KERNEL_DIR/Makefile"
log "Droidspaces: kernel $kmaj.$kmin"

if (( kmaj < 5 || (kmaj == 5 && kmin < 4) )); then
    die "Kernel $kmaj.$kmin is not GKI; only the GKI procedure is implemented. Set DROIDSPACES_SUPPORT=false."
fi

if is_true "${DROIDSPACES_RESOURCE_LIMITS:-false}"; then
    warn "Droidspaces: CPU/process limits ON: this breaks the GKI kABI. Vendor modules built against a kernel without them will be rejected."
else
    log "Droidspaces: CPU/process limits are off (kABI-unsafe on GKI); DROIDSPACES_RESOURCE_LIMITS=true enables them"
fi

ds_files=()
if (( kmaj > 6 || (kmaj == 6 && kmin >= 12) )); then
    ds_files+=("kernel-6.12/001.GKI-6.12-or-above-fix_sysvipc_kabi.patch")
else
    ds_files+=("below-kernel-6.12/$DROIDSPACES_SYSVIPC_PATCH")
    # POSIX_MQUEUE kABI fix is required for 5.10 and below
    if (( kmaj == 5 && kmin <= 10 )); then
        ds_files+=("below-kernel-6.12/002.5.10_or_lower_use_android_abi_padding_for_posix_mqueue.patch")
    fi
fi

for f in "${ds_files[@]}"; do
    name=$(basename "$f")
    dest="$CACHE_DIR/patches/droidspaces/${DROIDSPACES_SHA}/$name"
    cache_file "droidspaces:$name" "$DS_BASE/$f" "$dest" "$DROIDSPACES_SHA"

    # Already applied (dry-run of the reverse patch succeeds): re-runs on the
    # same tree skip cleanly instead of double-patching.
    if patch -p1 -R -f --dry-run -s < "$dest" > /dev/null 2>&1; then
        log "$name: already applied, skipping"
        continue
    fi
    log "Applying $name"
    patch -p1 < "$dest"
done

log "Droidspaces kABI patches applied"
