#!/usr/bin/env bash
# Patch the built arm64 Image with KernelPatch so SukiSU Nova can load KPMs.
#
# CONFIG_KPM=y is only half of KPM support: SukiSU's KPM loader is provided by
# a KernelPatch-patched kernel image. The SukiSU manager uses the same
# kptools/kpimg pair for its "KPM patch boot" action.
#
# Both downloaded tools are cached inside this repository's .cache/kpm
# directory and recorded in .cache/state.tsv like every other source.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/cache.sh"

: "${KERNEL_OUT:?}" "${CACHE_DIR:?}"

if ! is_true "${KPM_SUPPORT:-false}"; then
  log "KPM: disabled (KPM_SUPPORT=false)"
  exit 0
fi

cache_init

KPM_KP_VERSION="${KPM_KP_VERSION:-0.14.0}"
KP_DIR="$CACHE_DIR/kpm"
mkdir -p "$KP_DIR"

# The superkey authenticates the KPM module loader against the SukiSU manager.
# When the user does not provide one, generate a random key on this machine and
# persist it in the cache so every rebuild of this checkout keeps the same key.
generate_superkey() {
  local key=""
  if command -v openssl >/dev/null 2>&1; then
    key="$(openssl rand -hex 16)"
  elif [ -r /dev/urandom ]; then
    key="$(od -An -N16 -tx1 /dev/urandom | tr -d '[:space:]')"
  fi
  [ -n "$key" ] || die "could not generate a random KPM superkey; set KPM_SUPERKEY"
  printf '%s\n' "$key"
}

KPM_SUPERKEY="${KPM_SUPERKEY:-}"
if [ -z "$KPM_SUPERKEY" ]; then
  superkey_file="$KP_DIR/superkey"
  if [ -s "$superkey_file" ]; then
    KPM_SUPERKEY="$(cat "$superkey_file")"
    log "KPM: using cached superkey from $superkey_file"
  else
    KPM_SUPERKEY="$(generate_superkey)"
    ( umask 077; printf '%s\n' "$KPM_SUPERKEY" > "$superkey_file" )
    log "KPM: generated a random superkey and saved it to $superkey_file"
  fi
  export KPM_SUPERKEY
fi
log "KPM: superkey is $KPM_SUPERKEY (set KPM_SUPERKEY to choose your own)"

INPUT="$KERNEL_OUT/arch/arm64/boot/Image"
[ -f "$INPUT" ] || die "Kernel Image not found: $INPUT"

# Use explicit local files when provided (useful offline or for testing).
kptools="${KPM_KPTOOLS:-}"
if [ -z "$kptools" ]; then
  url="${KPM_KPTOOLS_URL:-https://github.com/SukiSU-Nova/SukiSU_KernelPatch_patch/releases/download/${KPM_KP_VERSION}/kptools-linux}"
  kptools="$KP_DIR/kptools-linux"
  cache_file kpm-kptools "$url" "$kptools" "${KPM_KP_VERSION}-${url}"
fi
[ -f "$kptools" ] || die "kptools not found: $kptools"
chmod +x "$kptools"

kpimg="${KPM_KPIMG:-}"
if [ -z "$kpimg" ]; then
  url="${KPM_KPIMG_URL:-https://github.com/SukiSU-Nova/SukiSU_KernelPatch_patch/releases/download/${KPM_KP_VERSION}/kpimg}"
  kpimg="$KP_DIR/kpimg"
  cache_file kpm-kpimg "$url" "$kpimg" "${KPM_KP_VERSION}-${url}"
fi
[ -f "$kpimg" ] || die "kpimg not found: $kpimg"

OUTPUT="$KERNEL_OUT/arch/arm64/boot/Image.kpm"
tmp="${OUTPUT}.tmp"
rm -f "$tmp" "$OUTPUT"

log "KPM: patching $INPUT with KernelPatch $KPM_KP_VERSION"
if ! "$kptools" -p -s "$KPM_SUPERKEY" -i "$INPUT" -k "$kpimg" -o "$tmp"; then
  rm -f "$tmp"
  die "kptools failed to patch $INPUT"
fi

[ -s "$tmp" ] || die "kptools produced an empty image"
if ! "$kptools" -l -i "$tmp" >/dev/null 2>&1; then
  warn "KPM: patched image could not be listed by kptools; keeping it anyway"
fi
mv -f "$tmp" "$OUTPUT"

log "KPM: wrote $OUTPUT"
