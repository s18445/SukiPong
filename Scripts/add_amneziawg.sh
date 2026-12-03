#!/usr/bin/env bash
# Build AmneziaWG into the kernel, next to the stock WireGuard.
#
# The source comes from the cached amnezia-vpn/amneziawg-linux-kernel-module
# checkout (build.sh only updates it when the pinned commit changes). The
# wg_* -> awg_* rename and compat fixes are done once per (AmneziaWG commit,
# kernel commit) pair and stored under .cache/processed/.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/cache.sh"

: "${KERNEL_DIR:?}" "${AMNEZIAWG_DIR:?}" "${AMNEZIAWG_SHA:?}" "${CACHE_DIR:?}" "${KERNEL_SHA:?}"

DEST="$KERNEL_DIR/drivers/net/amneziawg"
PROCESSED="$CACHE_DIR/processed/amneziawg/${AMNEZIAWG_SHA:0:12}-${KERNEL_SHA:0:12}"

actual=$(git -C "$AMNEZIAWG_DIR" rev-parse HEAD)
if [ "$actual" != "$AMNEZIAWG_SHA" ]; then
  die "AmneziaWG checkout is $actual, expected $AMNEZIAWG_SHA"
fi

if [ ! -d "$PROCESSED/src" ]; then
  log "AmneziaWG: processing ${AMNEZIAWG_SHA:0:12} for kernel ${KERNEL_SHA:0:12}"
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT

  cp -r "$AMNEZIAWG_DIR/src" "$tmp/src"
  # Out-of-tree leftovers: the external-module Makefile, DKMS and the test
  # harness. Kbuild is what an in-tree build reads.
  rm -rf "$tmp/src/Makefile" "$tmp/src/dkms.conf" "$tmp/src/tests"

  # Rename every global that can clash with the built-in WireGuard (or
  # anything else in vmlinux). The bogus_endpoints* module parameters keep
  # their names on the command line (amneziawg.bogus_endpoints=...).
  find "$tmp/src" -type f \( -name '*.c' -o -name '*.h' \) -exec sed -i \
      -e 's/\bwg_/awg_/g' \
      -e 's/\bjp_/awg_jp_/g' \
      -e 's/\bbogus_endpoints/awg_bogus_endpoints/g' \
      -e 's/module_param(awg_bogus_endpoints\([a-z0-9_]*\),/module_param_named(bogus_endpoints\1, awg_bogus_endpoints\1,/' \
      {} +

  # 32-bit ARM selects; these symbols don't exist on arm64.
  sed -i -E '/^\s*select (VFP|VFPv3|NEON|KERNEL_MODE_NEON)\b/d' "$tmp/src/Kconfig"

  # compat.h decides by version that 5.10.163+ has DEV_STATS_INC/ADD and
  # 5.10.215+ has timer_delete_sync: stable backports that Android's 5.10
  # skipped. Check this kernel's headers instead, and add what is missing.
  compat="$tmp/src/compat/compat.h"
  [ -f "$compat" ] || die "AmneziaWG compat.h not found: $compat"
  grep -q '^#endif /\* _WG_COMPAT_H \*/$' "$compat" \
      || die "AmneziaWG compat.h changed: no end marker"

  : > "$tmp/fallbacks"
  if ! grep -q 'define DEV_STATS_INC' "$KERNEL_DIR/include/linux/netdevice.h"; then
      cat >> "$tmp/fallbacks" <<'EOF'
#undef DEV_STATS_INC
#define DEV_STATS_INC(DEV, FIELD) ++DEV->stats.FIELD
#undef DEV_STATS_ADD
#define DEV_STATS_ADD(DEV, FIELD, VAL) DEV->stats.FIELD += VAL
EOF
  fi
  if ! grep -q 'timer_delete_sync' "$KERNEL_DIR/include/linux/timer.h"; then
      echo '#define timer_delete_sync(timer) del_timer_sync(timer)' >> "$tmp/fallbacks"
  fi
  if [ -s "$tmp/fallbacks" ]; then
      awk 'FNR == NR { add = add $0 "\n"; next }
           /^#endif \/\* _WG_COMPAT_H \*\/$/ { printf "/* SukiPong: backports this kernel lacks */\n%s\n", add }
           { print }' "$tmp/fallbacks" "$compat" > "$tmp/compat.h"
      mv "$tmp/compat.h" "$compat"
      log "AmneziaWG: added $(grep -c '^#define' "$tmp/fallbacks") compat fallback(s)"
  fi

  # Fail here, not halfway through a two-hour build, if a rename missed.
  if grep -rqE '^[a-z][^(;]*[ *]wg_[a-z0-9_]+\(' --include='*.c' "$tmp/src"; then
      die "AmneziaWG still defines wg_* functions after the rename"
  fi

  mkdir -p "$(dirname "$PROCESSED")"
  rm -rf "$PROCESSED"
  mkdir -p "$PROCESSED"
  mv "$tmp/src" "$PROCESSED/src"
  trap - EXIT
  rm -rf "$tmp"
fi

rm -rf "$DEST"
cp -r "$PROCESSED/src" "$DEST"

# Hook it into drivers/net, right after WireGuard.
cd "$KERNEL_DIR"
grep -q 'amneziawg/' drivers/net/Makefile \
    || sed -i '/^obj-\$(CONFIG_WIREGUARD) += wireguard\//a obj-$(CONFIG_AMNEZIAWG) += amneziawg/' drivers/net/Makefile
grep -q 'drivers/net/amneziawg/Kconfig' drivers/net/Kconfig \
    || sed -i '/^config EQUALIZER$/i source "drivers/net/amneziawg/Kconfig"\n' drivers/net/Kconfig
grep -q 'amneziawg/' drivers/net/Makefile \
    && grep -q 'drivers/net/amneziawg/Kconfig' drivers/net/Kconfig \
    || die "could not hook AmneziaWG into drivers/net"

log "AmneziaWG ${AMNEZIAWG_SHA:0:12} added as drivers/net/amneziawg"
