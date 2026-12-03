#!/usr/bin/env bash
# Integrate BakaSU into the kernel tree from the local cache.
#
# This mirrors what BakaSU's kernel/setup.sh does, but without cloning or
# running `git pull` during the build: build.sh has already synced the cached
# repository to the requested commit.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/cache.sh"

: "${KERNEL_DIR:?}" "${BAKASU_DIR:?}" "${BAKASU_SHA:?}"

if [ ! -d "$BAKASU_DIR/kernel" ]; then
  die "BakaSU kernel directory not found: $BAKASU_DIR/kernel"
fi

actual=$(git -C "$BAKASU_DIR" rev-parse HEAD)
if [ "$actual" != "$BAKASU_SHA" ]; then
  die "BakaSU checkout is $actual, expected $BAKASU_SHA"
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

# Replace any previous link/directory left by an earlier build.
if [ -L "$DRIVER_DIR/kernelsu" ] || [ -e "$DRIVER_DIR/kernelsu" ]; then
  rm -rf "$DRIVER_DIR/kernelsu"
fi
ln -s "$BAKASU_DIR/kernel" "$DRIVER_DIR/kernelsu"

grep -q "kernelsu" "$DRIVER_MAKEFILE" \
  || printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$DRIVER_MAKEFILE"

grep -q 'source "drivers/kernelsu/Kconfig"' "$DRIVER_KCONFIG" \
  || sed -i '/endmenu/i source "drivers/kernelsu/Kconfig"' "$DRIVER_KCONFIG"

log "BakaSU $BAKASU_REF at ${BAKASU_SHA:0:12} linked into $DRIVER_DIR/kernelsu"
