#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$SCRIPT_DIR/lib/cache.sh"

: "${KERNEL_DIR:?}" "${ANYKERNEL_DIR:?}" "${KERNEL_OUT:?}"

DIST_DIR="${DIST_DIR:-$REPO_ROOT/dist}"
mkdir -p "$DIST_DIR"
DIST_DIR="$(cd "$DIST_DIR" && pwd)"

# build.sh points this at Image.kpm when KPM support is enabled.
default_image="${KERNEL_OUT}/arch/arm64/boot/Image"
KERNEL_IMAGE="${KERNEL_IMAGE:-$default_image}"

if [ ! -f "$KERNEL_IMAGE" ]; then
  echo "ERROR: kernel Image not found: $KERNEL_IMAGE" >&2
  exit 1
fi

cp "$KERNEL_IMAGE" "${ANYKERNEL_DIR}/Image"
# Keep the compressed image only for the unmodified kernel. AnyKernel3 picks
# raw Image first, but a stale Image.gz would be misleading in the zip.
if [ "$KERNEL_IMAGE" = "$default_image" ]; then
  cp "${default_image}.gz" "${ANYKERNEL_DIR}/Image.gz" 2>/dev/null || true
fi

cp "$REPO_ROOT/Scripts/anykernel.sh" "${ANYKERNEL_DIR}/anykernel.sh"

root_label="SukiSU Nova"
if [ "${KSU_VARIANT:-sukisu}" = "bakasu" ]; then
  root_label="BakaSU"
fi
features=""
is_true "${SUSFS_SUPPORT:-false}" && features="$features + SUSFS"
is_true "${KPM_SUPPORT:-false}" && features="$features + KPM"
sed -i "s|^kernel.string=.*|kernel.string=SukiPong Kernel - ${root_label}${features} for Nothing Phone (2)|" \
  "${ANYKERNEL_DIR}/anykernel.sh"

cd "${ANYKERNEL_DIR}"
KERNEL_TYPE="${KERNEL_TYPE:-LineageOS}"
ZIP_NAME="SukiPong-${KERNEL_TYPE}.zip"
rm -f "${DIST_DIR}/${ZIP_NAME}"
zip -r9 "${DIST_DIR}/${ZIP_NAME}" ./*
echo "Wrote ${DIST_DIR}/${ZIP_NAME}"
