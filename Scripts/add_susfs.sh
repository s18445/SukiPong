#!/usr/bin/env bash
# Apply SUSFS from the local cache.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/cache.sh"

: "${KERNEL_DIR:?}" "${SUSFS_DIR:?}" "${SUSFS_BRANCH:?}" "${SUSFS_SHA:?}"

actual=$(git -C "$SUSFS_DIR" rev-parse HEAD 2>/dev/null || true)
if [ "$actual" != "$SUSFS_SHA" ]; then
  die "SUSFS checkout is ${actual:-unknown}, expected $SUSFS_SHA"
fi

cd "$KERNEL_DIR"

[ -d "$SUSFS_DIR/kernel_patches" ] || die "SUSFS patches not found in $SUSFS_DIR"

cp "$SUSFS_DIR"/kernel_patches/fs/* ./fs/
cp "$SUSFS_DIR"/kernel_patches/include/linux/* ./include/linux/

susfs_patch="$SUSFS_DIR/kernel_patches/50_add_susfs_in_${SUSFS_BRANCH}.patch"
[ -f "$susfs_patch" ] || die "SUSFS patch not found: $susfs_patch"

if is_true "${SUSFS_FORCE:-false}"; then
  patch -p1 --force < "$susfs_patch" || echo "Continuing despite patch failure"
else
  patch -p1 < "$susfs_patch"
fi

log "SUSFS $SUSFS_BRANCH applied"
