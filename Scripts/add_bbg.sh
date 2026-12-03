#!/usr/bin/env bash
# Integrate Baseband-guard from the local cache.
#
# This implements the modern-LSM path used by GKI kernels (the same steps as
# vc-teahouse/Baseband-guard's setup.sh), without cloning or pulling during
# the build. Pre-5.1 kernels are not supported here.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/cache.sh"

: "${KERNEL_DIR:?}" "${BBG_DIR:?}" "${BBG_SHA:?}"

actual=$(git -C "$BBG_DIR" rev-parse HEAD)
if [ "$actual" != "$BBG_SHA" ]; then
  die "Baseband-guard checkout is $actual, expected $BBG_SHA"
fi

cd "$KERNEL_DIR"

if [ -d security ]; then
  SECURITY_DIR=security
elif [ -d common/security ]; then
  SECURITY_DIR=common/security
else
  die "security/ directory not found in $KERNEL_DIR"
fi

if [ -d include ]; then
  INCLUDE_DIR=include
elif [ -d common/include ]; then
  INCLUDE_DIR=common/include
else
  die "include/ directory not found in $KERNEL_DIR"
fi

SECURITY_MAKEFILE="$SECURITY_DIR/Makefile"
SECURITY_KCONFIG="$SECURITY_DIR/Kconfig"
LSM_HOOKS_H="$INCLUDE_DIR/linux/lsm_hooks.h"
BBG_SYMLINK="$SECURITY_DIR/baseband-guard"

if [ ! -f "$LSM_HOOKS_H" ]; then
  die "Cannot find lsm_hooks.h at $LSM_HOOKS_H"
fi

if ! grep -q '#define DEFINE_LSM(lsm)' "$LSM_HOOKS_H"; then
  die "Pre-5.1 LSM style detected; this local BBG helper only supports GKI/modern kernels"
fi

if [ -L "$BBG_SYMLINK" ] || [ -e "$BBG_SYMLINK" ]; then
  rm -rf "$BBG_SYMLINK"
fi
rel="$(realpath --relative-to="$SECURITY_DIR" "$BBG_DIR")"
ln -s "$rel" "$BBG_SYMLINK"

if ! grep -q 'baseband-guard/baseband_guard.o' "$SECURITY_MAKEFILE"; then
  printf '\nobj-$(CONFIG_BBG) += baseband-guard/\n' >> "$SECURITY_MAKEFILE"
fi

if ! grep -q 'security/baseband-guard/Kconfig' "$SECURITY_KCONFIG"; then
  if grep -n '^endmenu[[:space:]]*$' "$SECURITY_KCONFIG" >/dev/null 2>&1; then
    awk '
      { a[NR] = $0 }
      END {
        last = 0
        for (i = 1; i <= NR; i++) if (a[i] ~ /^endmenu[[:space:]]*$/) last = i
        for (i = 1; i <= NR; i++) {
          if (i == last) print "source \"security/baseband-guard/Kconfig\""
          print a[i]
        }
      }
    ' "$SECURITY_KCONFIG" > "$SECURITY_KCONFIG.tmp" \
      && mv "$SECURITY_KCONFIG.tmp" "$SECURITY_KCONFIG"
  else
    printf '\nsource "security/baseband-guard/Kconfig"\n' >> "$SECURITY_KCONFIG"
  fi
fi

# Match the upstream setup.sh: add baseband_guard to the LSM default list.
sed -i '/^config LSM$/,/^help$/{ /^[[:space:]]*default/ { /baseband_guard/! s/selinux/selinux,baseband_guard/ } }' "$SECURITY_KCONFIG"

log "Baseband-guard ${BBG_SHA:0:12} linked into $SECURITY_DIR/baseband-guard"
