#!/usr/bin/env bash
# Produce a fastboot-flashable boot.img next to the AnyKernel3 zip.
#
# AnyKernel3 patches the ramdisk that is already installed on the phone, so it
# needs no base image. A standalone boot.img does: the stock LineageOS boot
# image for the current build supplies the ramdisk, cmdline and boot header.
# That image is downloaded once per LineageOS build and cached in
# .cache/stock/, then the SukiPong kernel replaces the stock kernel.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/cache.sh"

: "${KERNEL_OUT:?}" "${DIST_DIR:?}" "${CACHE_DIR:?}"
KERNEL_TYPE="${KERNEL_TYPE:-LineageOS}"

cache_init

if ! is_true "${BOOT_IMG_SUPPORT:-true}"; then
  log "boot.img: disabled (BOOT_IMG_SUPPORT=false)"
  exit 0
fi

KERNEL_IMAGE="${KERNEL_IMAGE:-$KERNEL_OUT/arch/arm64/boot/Image}"
[ -f "$KERNEL_IMAGE" ] || die "Kernel Image not found: $KERNEL_IMAGE"

command -v unpack_bootimg >/dev/null 2>&1 \
  || die "unpack_bootimg not found; install android-tools"
command -v mkbootimg >/dev/null 2>&1 \
  || die "mkbootimg not found; install android-tools"

STOCK_DIR="$CACHE_DIR/stock"
STOCK_CACHE="$STOCK_DIR/boot.img"
mkdir -p "$STOCK_DIR"

stock=""

# 1. An explicit local image always wins.
if [ -n "${STOCK_BOOT_IMG:-}" ]; then
  [[ "$STOCK_BOOT_IMG" = /* ]] || STOCK_BOOT_IMG="$PWD/$STOCK_BOOT_IMG"
  [ -f "$STOCK_BOOT_IMG" ] || die "STOCK_BOOT_IMG not found: $STOCK_BOOT_IMG"
  stock="$STOCK_BOOT_IMG"
  log "boot.img: using STOCK_BOOT_IMG=$stock"
fi

# 2. A direct URL, cached until the URL itself changes.
if [ -z "$stock" ] && [ -n "${BOOT_IMG_URL:-}" ]; then
  cache_file boot-img "$BOOT_IMG_URL" "$STOCK_CACHE" "$BOOT_IMG_URL"
  stock="$STOCK_CACHE"
fi

# 3. Otherwise ask the LineageOS download API for the latest build of the
#    device and reuse its boot.img (same ramdisk the ROM ships).
if [ -z "$stock" ]; then
  device="${LINEAGEOS_DEVICE:-Pong}"
  api="https://download.lineageos.org/api/v2/devices/${device}/builds"

  if is_true "${OFFLINE:-false}"; then
    if [ -f "$STOCK_CACHE" ]; then
      warn "boot.img: offline; using cached $STOCK_CACHE"
      stock="$STOCK_CACHE"
    else
      warn "boot.img: offline and no cached stock image; skipping boot.img"
      exit 0
    fi
  else
    info=$(curl -fsSL "$api" 2>/dev/null || true)
    if [ -z "$info" ]; then
      if [ -f "$STOCK_CACHE" ]; then
        warn "boot.img: cannot reach $api; using cached $STOCK_CACHE"
        stock="$STOCK_CACHE"
      else
        warn "boot.img: cannot reach $api and no cached stock image; skipping boot.img"
        exit 0
      fi
    else
      build_info=$(printf '%s' "$info" | python3 -c '
import json, sys
builds = json.load(sys.stdin)
build = builds[0]
for f in build["files"]:
    if f["filename"] == "boot.img":
        print(build["datetime"], f["filepath"])
        break
else:
    raise SystemExit("latest build has no boot.img")
' 2>/dev/null || true)

      if [ -z "$build_info" ]; then
        if [ -f "$STOCK_CACHE" ]; then
          warn "boot.img: could not read $api; using cached $STOCK_CACHE"
          stock="$STOCK_CACHE"
        else
          warn "boot.img: could not read $api; skipping boot.img"
          exit 0
        fi
      else
        read -r build_id filepath <<<"$build_info"
        url="https://mirrorbits.lineageos.org${filepath}"
        cache_file boot-img "$url" "$STOCK_CACHE" "$build_id"
        stock="$STOCK_CACHE"
      fi
    fi
  fi
fi

[ -n "$stock" ] || { warn "boot.img: no stock image; skipping boot.img"; exit 0; }

work=$(mktemp -d "$CACHE_DIR/staging/bootimg.XXXXXX")
trap 'rm -rf "$work"' EXIT

log "boot.img: unpacking $stock"
# The mkbootimg format prints shell-escaped arguments that rebuild the image
# exactly (header version, cmdline, os version, ramdisk, ...). The kernel
# argument is replaced below.
mkargs=$(unpack_bootimg --boot_img "$stock" --out "$work/unpacked" --format mkbootimg) \
  || die "unpack_bootimg failed on $stock"
eval "set -- $mkargs"

# Match the compression of the stock kernel, if any. Pong ships a plain Image,
# but keeping this generic makes STOCK_BOOT_IMG usable for other devices too.
kernel="$KERNEL_IMAGE"
stock_kernel="$work/unpacked/kernel"
magic=$(od -An -tx1 -N4 "$stock_kernel" 2>/dev/null | tr -d ' \n')
case "$magic" in
  02214c18) # legacy lz4
    command -v lz4 >/dev/null 2>&1 || die "stock kernel is lz4 but lz4 is missing"
    lz4 -l -12 -f "$KERNEL_IMAGE" "$work/Image.lz4" >/dev/null 2>&1
    kernel="$work/Image.lz4"
    ;;
  04224d18) # lz4 frame
    command -v lz4 >/dev/null 2>&1 || die "stock kernel is lz4 but lz4 is missing"
    lz4 -12 -f "$KERNEL_IMAGE" "$work/Image.lz4" >/dev/null 2>&1
    kernel="$work/Image.lz4"
    ;;
  1f8b*) # gzip
    gzip -n -9 -c "$KERNEL_IMAGE" > "$work/Image.gz"
    kernel="$work/Image.gz"
    ;;
esac

args=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --kernel) args+=(--kernel "$kernel"); shift 2 ;;
    --ramdisk) args+=(--ramdisk "$2"); shift 2 ;;
    *) args+=("$1"); shift ;;
  esac
done

log "boot.img: repacking with the SukiPong kernel"
mkbootimg "${args[@]}" -o "$work/boot.img"

out="$DIST_DIR/SukiPong-${KERNEL_TYPE}-boot.img"
mkdir -p "$DIST_DIR"
mv -f "$work/boot.img" "$out"
log "boot.img: wrote $out"
