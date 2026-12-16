#!/usr/bin/env bash
# SukiPong local build for Arch Linux (and Arch derivatives such as CachyOS).
#
# Configuration is entirely environment-driven. A build.env file next to this
# script is read when present, but variables already set in the shell always
# win. See build.env.example for every supported variable.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$REPO_ROOT"

load_env_file() {
  local file=$1 line key val
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    [[ "$line" =~ ^[[:space:]]*$ ]] && continue
    if [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
      key="${BASH_REMATCH[1]}"
      val="${BASH_REMATCH[2]}"
      if [[ "$val" =~ ^\"(.*)\"$ ]]; then val="${BASH_REMATCH[1]}"; fi
      if [[ "$val" =~ ^\'(.*)\'$ ]]; then val="${BASH_REMATCH[1]}"; fi
      # Shell environment wins over the file.
      if [ -z "${!key+x}" ]; then
        export "$key=$val"
      fi
    fi
  done < "$file"
}

load_env_file "$REPO_ROOT/build.env"
source "$REPO_ROOT/Scripts/lib/cache.sh"

# ---------------------------------------------------------------------------
# Defaults
# ---------------------------------------------------------------------------
DEFAULT_KERNEL_REPO="https://github.com/Pong-Development/kernel_nothing_sm8475"
export KERNEL_REPO="${KERNEL_REPO:-$DEFAULT_KERNEL_REPO}"
# Empty = the repository's default branch, i.e. its latest commit. Set a
# branch, tag, or 40-character commit SHA to pin a specific revision.
export KERNEL_BRANCH="${KERNEL_BRANCH:-}"
# A different kernel remote gets its own checkout and build output. Sharing
# .cache/repos/kernel would mix shallow histories and stale objects between
# unrelated kernels; the default remote keeps the existing paths.
KERNEL_REPO_NORMALIZED="${KERNEL_REPO%/}"
KERNEL_REPO_NORMALIZED="${KERNEL_REPO_NORMALIZED%.git}"
KERNEL_REPO_NORMALIZED="${KERNEL_REPO_NORMALIZED%/}"
if [ "$KERNEL_REPO_NORMALIZED" = "$DEFAULT_KERNEL_REPO" ]; then
  KERNEL_CACHE_SLUG=""
  KERNEL_CACHE_NAME="kernel"
else
  KERNEL_CACHE_SLUG=$(repo_cache_slug "$KERNEL_REPO")
  KERNEL_CACHE_NAME="kernel-$KERNEL_CACHE_SLUG"
fi
export KERNEL_CACHE_SLUG KERNEL_CACHE_NAME
export KERNEL_DEFCONFIG="${KERNEL_DEFCONFIG:-gki_defconfig}"
export EXTRA_CONFIGS="${EXTRA_CONFIGS:-vendor/waipio_GKI.config vendor/nothing/waipio_GKI.config vendor/debugfs.config}"
export EXTRA_PATCHES_DIR="${EXTRA_PATCHES_DIR:-}"

export SUSFS_SUPPORT="${SUSFS_SUPPORT:-true}"
# SUSFS_BRANCH selects the kernel-compatible patch set and also the default
# git ref. SUSFS_REF overrides the ref (empty = SUSFS_BRANCH, which tracks the
# latest commit on that branch). Set SUSFS_REF to a commit SHA to pin it.
export SUSFS_BRANCH="${SUSFS_BRANCH:-gki-android13-5.10}"
export SUSFS_REF="${SUSFS_REF:-$SUSFS_BRANCH}"
export SUSFS_FORCE="${SUSFS_FORCE:-false}"

export BBG_SUPPORT="${BBG_SUPPORT:-false}"
# Empty = latest commit of the default branch; set a branch/tag/commit to pin.
export BBG_REF="${BBG_REF:-}"

export BAKASU_REF="${BAKASU_REF:-}"

# Root implementation. SukiSU Nova is the default; BakaSU and FinaSU are opt-in.
# KPM is a SukiSU-only feature, so BakaSU/FinaSU + KPM is rejected below.
export KSU_VARIANT="${KSU_VARIANT:-sukisu}"
case "${KSU_VARIANT,,}" in
  bakasu|sukisu|finasu) export KSU_VARIANT="${KSU_VARIANT,,}" ;;
  *) die "KSU_VARIANT must be bakasu, sukisu, or finasu, got: $KSU_VARIANT" ;;
esac
log "Root variant: $KSU_VARIANT"
# Hook backend override. auto selects SUSFS Inline when SUSFS is enabled and
# the variant's normal fallback otherwise; other values are validated below.
export KSU_HOOK_BACKEND="${KSU_HOOK_BACKEND:-auto}"
export SUKISU_REPO="${SUKISU_REPO:-https://github.com/SukiSU-Nova/SukiSU-Nova.git}"
# Branch, tag, or 40-character commit. builtin-new is the default because it
# carries both KPM and the CONFIG_KSU_SUSFS options used by the SUSFS patch.
export SUKISU_REF="${SUKISU_REF:-builtin-new}"
export FINASU_REPO="${FINASU_REPO:-https://github.com/LyraVoid/FinaSU.git}"
# Branch, tag, or 40-character commit. dev is the default branch.
export FINASU_REF="${FINASU_REF:-dev}"

export KPM_SUPPORT="${KPM_SUPPORT:-false}"
if is_true "$KPM_SUPPORT" && [ "$KSU_VARIANT" != "sukisu" ]; then
  die "KPM_SUPPORT=true requires KSU_VARIANT=sukisu (BakaSU/FinaSU and KPM cannot be enabled together)"
fi
# KernelPatch release used for kptools-linux/kpimg. The tools are cached in
# this repository's .cache/kpm directory, like every other source.
export KPM_KP_VERSION="${KPM_KP_VERSION:-0.14.0}"
export KPM_KPTOOLS="${KPM_KPTOOLS:-}"
export KPM_KPIMG="${KPM_KPIMG:-}"
export KPM_KPTOOLS_URL="${KPM_KPTOOLS_URL:-}"
export KPM_KPIMG_URL="${KPM_KPIMG_URL:-}"
# Empty = generate a random superkey on this machine once and reuse it from
# .cache/kpm/superkey. Set it explicitly to use a key you already have.
export KPM_SUPERKEY="${KPM_SUPERKEY:-}"
# CONFIG_KALLSYMS_ALL is enabled by default for every variant (SukiSU, BakaSU
# and FinaSU; FinaSU built-in requires it). Set KALLSYMS_ALL=false to drop data
# symbols, except FinaSU which rejects the build without it.
# KPM_KALLSYMS_ALL is the legacy KPM-only name and still works as an override.
if [ -n "${KPM_KALLSYMS_ALL:-}" ]; then
  KALLSYMS_ALL="$KPM_KALLSYMS_ALL"
fi
export KALLSYMS_ALL="${KALLSYMS_ALL:-true}"
export KPM_KALLSYMS_ALL="$KALLSYMS_ALL"

export AMNEZIAWG_SUPPORT="${AMNEZIAWG_SUPPORT:-false}"
export AMNEZIAWG_REF="${AMNEZIAWG_REF:-}"

export DROIDSPACES_SUPPORT="${DROIDSPACES_SUPPORT:-true}"
export DROIDSPACES_REF="${DROIDSPACES_REF:-}"
export DROIDSPACES_SYSVIPC_PATCH="${DROIDSPACES_SYSVIPC_PATCH:-001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch}"
export DROIDSPACES_RESOURCE_LIMITS="${DROIDSPACES_RESOURCE_LIMITS:-false}"

# --- boot.img output -------------------------------------------------------
# Also produce a fastboot-flashable boot.img next to the AnyKernel3 zip. The
# stock LineageOS boot.img for LINEAGEOS_DEVICE supplies the ramdisk; it is
# downloaded once per LineageOS build and cached in .cache/stock/.
export BOOT_IMG_SUPPORT="${BOOT_IMG_SUPPORT:-true}"
export STOCK_BOOT_IMG="${STOCK_BOOT_IMG:-}"
export BOOT_IMG_URL="${BOOT_IMG_URL:-}"
export LINEAGEOS_DEVICE="${LINEAGEOS_DEVICE:-Pong}"

KERNEL_TYPE_WAS_SET=false
[ -n "${KERNEL_TYPE:-}" ] && KERNEL_TYPE_WAS_SET=true
export KERNEL_TYPE="${KERNEL_TYPE:-LineageOS}"
# Keep BakaSU/FinaSU/KPM artifacts from overwriting the default SukiSU release names
# when the user did not choose a name explicitly. Explicit KERNEL_TYPE wins.
if [ "$KERNEL_TYPE_WAS_SET" = false ]; then
  if [ "$KSU_VARIANT" = "bakasu" ]; then
    KERNEL_TYPE="LineageOS-BakaSU"
  elif [ "$KSU_VARIANT" = "finasu" ]; then
    KERNEL_TYPE="LineageOS-FinaSU"
  fi
  if is_true "$KPM_SUPPORT"; then
    KERNEL_TYPE="${KERNEL_TYPE}-KPM"
  fi
fi
export BUILD_ALL="${BUILD_ALL:-false}"
export INSTALL_DEPS="${INSTALL_DEPS:-false}"
export CHECK_ONLY="${CHECK_ONLY:-false}"
export OFFLINE="${OFFLINE:-false}"
export REFRESH="${REFRESH:-false}"
export CLEAN_OUT="${CLEAN_OUT:-false}"
export CLEAN_CACHE="${CLEAN_CACHE:-false}"
export KEEP_OUT="${KEEP_OUT:-false}"

export AK3_REPO="${AK3_REPO:-https://github.com/osm0sis/AnyKernel3.git}"
export AK3_REF="${AK3_REF:-}"
export SUSFS_REPO="${SUSFS_REPO:-https://gitlab.com/simonpunk/susfs4ksu.git}"
# GitLab is occasionally unreachable; retry the same ref against this GitHub
# mirror before failing. Set it empty to disable the fallback.
export SUSFS_REPO_FALLBACK="${SUSFS_REPO_FALLBACK:-https://github.com/guruji-byte/susfs4ksu.git}"
export BAKASU_REPO="${BAKASU_REPO:-https://github.com/Baka-SU/BakaSU.git}"
export AMNEZIAWG_REPO="${AMNEZIAWG_REPO:-https://github.com/amnezia-vpn/amneziawg-linux-kernel-module.git}"
export BBG_REPO="${BBG_REPO:-https://github.com/vc-teahouse/Baseband-guard.git}"
export DROIDSPACES_REPO="${DROIDSPACES_REPO:-https://github.com/ravindu644/Droidspaces-OSS.git}"

export CACHE_DIR="${SUKIPONG_CACHE:-${BAKAPONG_CACHE:-$REPO_ROOT/.cache}}"
export DIST_DIR="${DIST_DIR:-$REPO_ROOT/dist}"
export CCACHE_DIR="${CCACHE_DIR:-$CACHE_DIR/ccache}"
export CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-15G}"

KERNEL_TYPE="${KERNEL_TYPE//[^A-Za-z0-9._-]/-}"
[ -n "$KERNEL_TYPE" ] || die "KERNEL_TYPE must not be empty"
export KERNEL_TYPE

if [ -n "$KERNEL_CACHE_SLUG" ]; then
  export KERNEL_OUT="${KERNEL_OUT:-$CACHE_DIR/out/$KERNEL_TYPE-$KERNEL_CACHE_SLUG}"
else
  export KERNEL_OUT="${KERNEL_OUT:-$CACHE_DIR/out/$KERNEL_TYPE}"
fi
if [ -z "${JOBS:-}" ]; then
  JOBS=$(( $(nproc) / 2 ))
  [ "$JOBS" -lt 1 ] && JOBS=1
fi
[[ "$JOBS" =~ ^[0-9]+$ ]] && [ "$JOBS" -ge 1 ] \
  || die "JOBS must be a positive integer"
export JOBS

# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------
validate_booleans() {
  local var val
  for var in \
    SUSFS_SUPPORT SUSFS_FORCE BBG_SUPPORT AMNEZIAWG_SUPPORT \
    DROIDSPACES_SUPPORT DROIDSPACES_RESOURCE_LIMITS KPM_SUPPORT KALLSYMS_ALL KPM_KALLSYMS_ALL BUILD_ALL \
    BOOT_IMG_SUPPORT INSTALL_DEPS CHECK_ONLY OFFLINE REFRESH CLEAN_OUT \
    CLEAN_CACHE KEEP_OUT; do
    val="${!var}"
    case "${val,,}" in
      1|true|yes|on|0|false|no|off) ;;
      *) die "$var must be a boolean (true/false), got: $val" ;;
    esac
    # Normalise so the helper scripts only ever see "true" or "false".
    if is_true "$val"; then
      export "$var=true"
    else
      export "$var=false"
    fi
  done
}

validate_hook_backend() {
  local backend="${KSU_HOOK_BACKEND,,}"
  backend="${backend//-/_}"
  case "$backend" in
    auto|susfs_inline|tracepoint|manual|branch_link|tamper_syscall_table|kprobes) ;;
    *)
      die "KSU_HOOK_BACKEND must be auto, susfs_inline, tracepoint, manual, branch_link, tamper_syscall_table, or kprobes (got: $KSU_HOOK_BACKEND)"
      ;;
  esac
  export KSU_HOOK_BACKEND="$backend"

  case "$backend" in
    auto) ;;
    susfs_inline)
      is_true "$SUSFS_SUPPORT" \
        || die "KSU_HOOK_BACKEND=susfs_inline requires SUSFS_SUPPORT=true"
      ;;
    tracepoint)
      case "$KSU_VARIANT" in
        finasu) ;;
        bakasu)
          is_true "$SUSFS_SUPPORT" \
            && die "KSU_HOOK_BACKEND=tracepoint requires SUSFS_SUPPORT=false for BakaSU (SUSFS uses its inline hook backend)"
          ;;
        sukisu)
          die "KSU_HOOK_BACKEND=tracepoint is not supported by SukiSU; use branch_link/tamper_syscall_table, or SUKISU_REF=main with kprobes"
          ;;
      esac
      ;;
    manual)
      [ "$KSU_VARIANT" = "bakasu" ] \
        || die "KSU_HOOK_BACKEND=manual is only supported by KSU_VARIANT=bakasu"
      is_true "$SUSFS_SUPPORT" \
        && die "KSU_HOOK_BACKEND=manual requires SUSFS_SUPPORT=false"
      ;;
    branch_link|tamper_syscall_table)
      [ "$KSU_VARIANT" = "sukisu" ] \
        || die "KSU_HOOK_BACKEND=$backend is only supported by KSU_VARIANT=sukisu"
      is_true "$SUSFS_SUPPORT" \
        && die "KSU_HOOK_BACKEND=$backend requires SUSFS_SUPPORT=false (SUSFS uses inline hooks)"
      ;;
    kprobes)
      [ "$KSU_VARIANT" = "sukisu" ] \
        || die "KSU_HOOK_BACKEND=kprobes is only supported by KSU_VARIANT=sukisu"
      is_true "$SUSFS_SUPPORT" \
        && die "KSU_HOOK_BACKEND=kprobes requires SUSFS_SUPPORT=false"
      ;;
  esac
}

check_arch() {
  local pretty="unknown"
  if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    pretty="${PRETTY_NAME:-unknown}"
  fi
  if [[ "${ID:-}" != "arch" && "${ID_LIKE:-}" != *arch* ]]; then
    warn "This build is tuned for Arch Linux (pacman). Detected: $pretty"
  fi
}

install_deps() {
  command -v pacman >/dev/null 2>&1 || die "pacman not found; this build expects Arch Linux"
  local pkgs=(
    base-devel bc bison flex libelf openssl ccache lz4 zip unzip python
    clang llvm lld cpio git rsync wget tar xz zstd perl pahole android-tools
  )
  log "Installing build dependencies with pacman..."
  if [ "$(id -u)" -eq 0 ]; then
    pacman -S --needed --noconfirm "${pkgs[@]}"
  else
    command -v sudo >/dev/null 2>&1 || die "sudo not found; run this as root or install sudo"
    sudo pacman -S --needed --noconfirm "${pkgs[@]}"
  fi
}

check_tools() {
  local required=(git curl) missing=() cmd
  if ! is_true "$CHECK_ONLY"; then
    required+=(
      make clang ld.lld ccache bc bison flex zip cpio python3 patch tar perl
    )
    if is_true "$BOOT_IMG_SUPPORT"; then
      required+=(unpack_bootimg mkbootimg)
    fi
  fi
  for cmd in "${required[@]}"; do
    command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    die "Missing tools: ${missing[*]}. Run: INSTALL_DEPS=true ./build.sh"
  fi
  if ! is_true "$CHECK_ONLY" && ! command -v pahole >/dev/null 2>&1; then
    warn "pahole not found; BTF generation may fail if the config needs it"
  fi
}

setup_ccache() {
  mkdir -p "$CCACHE_DIR" "$CACHE_DIR/bin"
  export CCACHE_DIR CCACHE_MAXSIZE CCACHE_COMPRESS=1
  export CCACHE_BASEDIR="$REPO_ROOT"
  ccache -M "$CCACHE_MAXSIZE" >/dev/null
  ccache -z >/dev/null
  local ccache_bin c
  ccache_bin="$(command -v ccache)"
  for c in clang clang++ gcc g++; do
    ln -sfn "$ccache_bin" "$CACHE_DIR/bin/$c"
  done
  export PATH="$CACHE_DIR/bin:$PATH"
}

resolve_paths() {
  mkdir -p "$CACHE_DIR" "$DIST_DIR"
  CACHE_DIR="$(cd "$CACHE_DIR" && pwd)"
  DIST_DIR="$(cd "$DIST_DIR" && pwd)"
  export CACHE_DIR DIST_DIR
  export CCACHE_DIR="${CCACHE_DIR:-$CACHE_DIR/ccache}"
  local p
  for p in "$CACHE_DIR" "$DIST_DIR" "$KERNEL_OUT"; do
    case "$p" in
      *" "*) die "CACHE_DIR, DIST_DIR and KERNEL_OUT must not contain spaces" ;;
    esac
  done
}

apply_extra_patches() {
  [ -n "$EXTRA_PATCHES_DIR" ] || return 0
  local patch_dir="$EXTRA_PATCHES_DIR" patch
  [[ "$patch_dir" = /* ]] || patch_dir="$REPO_ROOT/$patch_dir"
  [ -d "$patch_dir" ] || die "EXTRA_PATCHES_DIR not found: $patch_dir"
  while IFS= read -r -d '' patch; do
    log "Applying extra patch $(basename "$patch")"
    ( cd "$KERNEL_DIR" && patch -p1 < "$patch" )
  done < <(find "$patch_dir" -maxdepth 1 -type f \
    \( -name '*.patch' -o -name '*.diff' \) -print0 | sort -z)
}

# Restore the cached kernel checkout to its pristine commit. Integration
# (KSU copy/link, SUSFS/Droidspaces/extra patches) dirties both tracked files
# and untracked paths in $KERNEL_DIR; the build output itself lives under
# $KERNEL_OUT, so once packaging is done (or rejects are saved on failure)
# the tree can -- and should -- be left clean for the next build/inspection.
clean_kernel_tree() {
  [ -n "${KERNEL_DIR:-}" ] && [ -d "${KERNEL_DIR:-}/.git" ] \
    && [ -n "${KERNEL_SHA:-}" ] || return 0
  log "Restoring kernel tree to a clean state at ${KERNEL_SHA:0:12}"
  git -C "$KERNEL_DIR" reset -q --hard "$KERNEL_SHA" 2>/dev/null || return 0
  git -C "$KERNEL_DIR" clean -q -fdx
}

collect_artifacts() {
  local rc=$?
  set +e
  if [ "$rc" -eq 0 ] || is_true "${CHECK_ONLY:-false}"; then
    exit "$rc"
  fi

  local kdir="${KERNEL_DIR:-}" out="${KERNEL_OUT:-}"
  local type="${KERNEL_TYPE:-unknown}"
  local rej="$DIST_DIR/rej-$type"

  if [ -n "$kdir" ] && [ -d "$kdir" ]; then
    while IFS= read -r -d '' f; do
      local rel="${f#"$kdir"/}"
      local orig="${f%.rej}"
      mkdir -p "$rej/$(dirname "$rel")"
      cp "$f" "$rej/$rel"
      if [ -f "$orig" ]; then
        cp "$orig" "$rej/${rel%.rej}"
      fi
    done < <(find "$kdir" -name '*.rej' -print0 2>/dev/null)
  fi

  if [ -n "$out" ] && [ -f "$out/.config" ]; then
    cp "$out/.config" "$DIST_DIR/config-$type-SukiPong"
  fi
  # Rejects/.config are saved above; leave the kernel tree clean regardless
  # of outcome. (Success and CHECK_ONLY exit before this point: success is
  # cleaned in main_single, and a check must not modify the tree.)
  clean_kernel_tree || true
  exit "$rc"
}

# ---------------------------------------------------------------------------
# Single build
# ---------------------------------------------------------------------------
main_single() {
  resolve_paths
  if is_true "$CLEAN_CACHE"; then
    log "Removing cache $CACHE_DIR"
    rm -rf "$CACHE_DIR"
    mkdir -p "$CACHE_DIR"
  fi
  cache_init

  if is_true "$INSTALL_DEPS"; then
    install_deps
  fi
  check_arch
  check_tools

  local prev_kernel_sha
  prev_kernel_sha=$(state_get "$KERNEL_CACHE_NAME" || true)

  log "Resolving sources (cache: $CACHE_DIR)"
  KERNEL_DIR="$CACHE_DIR/repos/$KERNEL_CACHE_NAME"
  KERNEL_SHA=$(sync_repo "$KERNEL_CACHE_NAME" "$KERNEL_REPO" "$KERNEL_BRANCH")
  export KERNEL_DIR KERNEL_SHA

  ANYKERNEL_REPO_DIR="$CACHE_DIR/repos/anykernel3"
  AK3_SHA=$(sync_repo anykernel3 "$AK3_REPO" "$AK3_REF")
  export ANYKERNEL_REPO_DIR AK3_SHA

  SUSFS_SHA=""
  SUSFS_DIR=""
  if is_true "$SUSFS_SUPPORT"; then
    SUSFS_DIR="$CACHE_DIR/repos/susfs"
    SUSFS_SHA=$(sync_repo_with_fallback susfs "$SUSFS_REPO" "$SUSFS_REF" "$SUSFS_REPO_FALLBACK")
    export SUSFS_DIR SUSFS_SHA
  fi

  BAKASU_DIR=""
  BAKASU_SHA=""
  SUKISU_DIR=""
  SUKISU_SHA=""
  FINASU_DIR=""
  FINASU_SHA=""
  if [ "$KSU_VARIANT" = "sukisu" ]; then
    SUKISU_DIR="$CACHE_DIR/repos/sukisu"
    SUKISU_SHA=$(sync_repo sukisu "$SUKISU_REPO" "$SUKISU_REF")
    export SUKISU_DIR SUKISU_SHA
  elif [ "$KSU_VARIANT" = "finasu" ]; then
    FINASU_DIR="$CACHE_DIR/repos/finasu"
    FINASU_SHA=$(sync_repo finasu "$FINASU_REPO" "$FINASU_REF")
    export FINASU_DIR FINASU_SHA
  else
    BAKASU_DIR="$CACHE_DIR/repos/bakasu"
    BAKASU_SHA=$(sync_repo bakasu "$BAKASU_REPO" "$BAKASU_REF")
    export BAKASU_DIR BAKASU_SHA
  fi

  AMNEZIAWG_SHA=""
  AMNEZIAWG_DIR=""
  if is_true "$AMNEZIAWG_SUPPORT"; then
    AMNEZIAWG_DIR="$CACHE_DIR/repos/amneziawg"
    AMNEZIAWG_SHA=$(sync_repo amneziawg "$AMNEZIAWG_REPO" "$AMNEZIAWG_REF")
    export AMNEZIAWG_DIR AMNEZIAWG_SHA
  fi

  BBG_SHA=""
  BBG_DIR=""
  if is_true "$BBG_SUPPORT"; then
    BBG_DIR="$CACHE_DIR/repos/bbg"
    BBG_SHA=$(sync_repo bbg "$BBG_REPO" "$BBG_REF")
    export BBG_DIR BBG_SHA
  fi

  DROIDSPACES_SHA=""
  if is_true "$DROIDSPACES_SUPPORT"; then
    DROIDSPACES_SHA=$(resolve_remote_sha "$DROIDSPACES_REPO" "$DROIDSPACES_REF" || true)
    if [ -z "$DROIDSPACES_SHA" ]; then
      DROIDSPACES_SHA=$(state_get droidspaces-ref || true)
      if [ -n "$DROIDSPACES_SHA" ]; then
        warn "droidspaces: cannot reach $DROIDSPACES_REPO; using cached ${DROIDSPACES_SHA:0:12}"
      fi
    fi
    [ -n "$DROIDSPACES_SHA" ] || die "Cannot resolve DROIDSPACES_REF=$DROIDSPACES_REF"
    if ! is_true "$CHECK_ONLY"; then
      state_set droidspaces-ref "$DROIDSPACES_REPO" "$DROIDSPACES_REF" "$DROIDSPACES_SHA"
    fi
    export DROIDSPACES_SHA
  fi

  if is_true "$CHECK_ONLY"; then
    log "Check complete; no build was performed"
    return 0
  fi

  if is_true "$CLEAN_OUT"; then
    log "Removing build output $KERNEL_OUT"
    rm -rf "$KERNEL_OUT"
  fi

  if [ -n "$prev_kernel_sha" ] && [ "$prev_kernel_sha" != "$KERNEL_SHA" ] && ! is_true "$KEEP_OUT"; then
    log "Kernel commit changed; clearing $KERNEL_OUT"
    rm -rf "$KERNEL_OUT"
  fi

  mkdir -p "$KERNEL_OUT"
  KERNEL_OUT="$(cd "$KERNEL_OUT" && pwd)"
  export KERNEL_OUT

  setup_ccache

  log "Preparing kernel tree"
  git -C "$KERNEL_DIR" reset -q --hard "$KERNEL_SHA"
  git -C "$KERNEL_DIR" clean -q -fdx

  if [ "$KSU_VARIANT" = "sukisu" ]; then
    log "Integrating SukiSU Nova ($SUKISU_REF)"
    bash "$REPO_ROOT/Scripts/add_sukisu.sh"
  elif [ "$KSU_VARIANT" = "finasu" ]; then
    log "Integrating FinaSU ($FINASU_REF)"
    bash "$REPO_ROOT/Scripts/add_finasu.sh"
  else
    log "Integrating BakaSU ($BAKASU_REF)"
    bash "$REPO_ROOT/Scripts/add_bakasu.sh"
  fi

  apply_extra_patches

  if is_true "$SUSFS_SUPPORT"; then
    log "Applying SUSFS ($SUSFS_BRANCH)"
    bash "$REPO_ROOT/Scripts/add_susfs.sh"
  fi

  if is_true "$BBG_SUPPORT"; then
    log "Integrating Baseband-guard ($BBG_REF)"
    bash "$REPO_ROOT/Scripts/add_bbg.sh"
  fi

  if is_true "$AMNEZIAWG_SUPPORT"; then
    log "Integrating AmneziaWG ($AMNEZIAWG_REF)"
    bash "$REPO_ROOT/Scripts/add_amneziawg.sh"
  fi

  if is_true "$DROIDSPACES_SUPPORT"; then
    log "Applying Droidspaces patches ($DROIDSPACES_REF)"
    bash "$REPO_ROOT/Scripts/add_droidspaces.sh"
  fi

  log "Building kernel ($KERNEL_TYPE, jobs=$JOBS)"
  export DEFCONFIG="$KERNEL_DEFCONFIG"
  export DEFCONFIG_FRAGS="$EXTRA_CONFIGS"
  export MAKE_ARGS="ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- CROSS_COMPILE_COMPAT=arm-linux-gnueabi- LLVM=1 LLVM_IAS=1 LD=ld.lld HOSTLD=ld.lld CC=clang CXX=clang++ HOSTCC=clang HOSTCXX=clang++ O=$KERNEL_OUT"
  bash "$REPO_ROOT/Scripts/build_kernel.sh"

  KERNEL_IMAGE="$KERNEL_OUT/arch/arm64/boot/Image"
  if is_true "$KPM_SUPPORT"; then
    log "Patching kernel Image for KPM (KernelPatch $KPM_KP_VERSION)"
    bash "$REPO_ROOT/Scripts/patch_kpm.sh"
    KERNEL_IMAGE="$KERNEL_OUT/arch/arm64/boot/Image.kpm"
  fi
  export KERNEL_IMAGE

  log "Packaging AnyKernel3"
  local stage="$CACHE_DIR/staging/anykernel3-$KERNEL_TYPE"
  rm -rf "$stage"
  mkdir -p "$stage"
  git -C "$ANYKERNEL_REPO_DIR" archive "$AK3_SHA" | tar -x -C "$stage"
  export ANYKERNEL_DIR="$stage"
  bash "$REPO_ROOT/Scripts/package_anykernel.sh"

  if is_true "$BOOT_IMG_SUPPORT"; then
    log "Packaging boot.img"
    if ! bash "$REPO_ROOT/Scripts/package_boot_img.sh"; then
      warn "boot.img generation failed; the AnyKernel3 zip is still available"
    fi
  fi

  clean_kernel_tree || warn "failed to restore the kernel tree to a clean state"

  log "Build complete: $DIST_DIR/SukiPong-$KERNEL_TYPE.zip"
  if [ -f "$DIST_DIR/SukiPong-$KERNEL_TYPE-boot.img" ]; then
    log "               $DIST_DIR/SukiPong-$KERNEL_TYPE-boot.img"
  fi
  log "  kernel:     $KERNEL_SHA"
  log "  AnyKernel3: $AK3_SHA"
  if [ "$KSU_VARIANT" = "sukisu" ]; then
    log "  SukiSU:     $SUKISU_SHA ($SUKISU_REF)"
  elif [ "$KSU_VARIANT" = "finasu" ]; then
    log "  FinaSU:     $FINASU_SHA ($FINASU_REF)"
  else
    log "  BakaSU:     $BAKASU_SHA"
  fi
  if is_true "$SUSFS_SUPPORT"; then log "  SUSFS:      $SUSFS_SHA"; fi
  if is_true "$BBG_SUPPORT"; then log "  BBG:        $BBG_SHA"; fi
  if is_true "$AMNEZIAWG_SUPPORT"; then log "  AmneziaWG:  $AMNEZIAWG_SHA"; fi
  if is_true "$DROIDSPACES_SUPPORT"; then log "  Droidspaces:$DROIDSPACES_SHA"; fi
  if is_true "$KPM_SUPPORT"; then log "  KPM:        enabled (KernelPatch $KPM_KP_VERSION)"; fi
  return 0
}

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------
validate_booleans
validate_hook_backend

if is_true "$BUILD_ALL"; then
  is_true "$INSTALL_DEPS" && install_deps
  check_arch
  if is_true "$CLEAN_CACHE"; then
    log "Removing cache $CACHE_DIR"
    rm -rf "$CACHE_DIR"
  fi
  mkdir -p "$CACHE_DIR" "$DIST_DIR"

  root_suffix=""
  if [ "$KSU_VARIANT" = "bakasu" ]; then
    root_suffix="-BakaSU"
  elif [ "$KSU_VARIANT" = "finasu" ]; then
    root_suffix="-FinaSU"
  fi
  if is_true "$KPM_SUPPORT"; then
    root_suffix="${root_suffix}-KPM"
  fi

  variants=(
    "LineageOS|false|false"
    "LineageOS-AWG|true|false"
    "LineageOS-DS|false|true"
    "LineageOS-AWG-DS|true|true"
  )
  for spec in "${variants[@]}"; do
    IFS='|' read -r type awg ds <<<"$spec"
    log "=== Building $type$root_suffix ==="
    if ! env \
      BUILD_ALL=false \
      KSU_VARIANT="$KSU_VARIANT" \
      KSU_HOOK_BACKEND="$KSU_HOOK_BACKEND" \
      KPM_SUPPORT="$KPM_SUPPORT" \
      KERNEL_TYPE="$type$root_suffix" \
      KERNEL_OUT= \
      AMNEZIAWG_SUPPORT="$awg" \
      DROIDSPACES_SUPPORT="$ds" \
      SUSFS_FORCE=false \
      BBG_SUPPORT=false \
      DROIDSPACES_RESOURCE_LIMITS=false \
      INSTALL_DEPS=false \
      CLEAN_CACHE=false \
      "$REPO_ROOT/build.sh"; then
      die "Build failed for $type"
    fi
  done
  exit 0
fi

mkdir -p "$DIST_DIR"
DIST_DIR="$(cd "$DIST_DIR" && pwd)"
LOG_FILE="$DIST_DIR/build-${KERNEL_TYPE}-$(date +%Y%m%d-%H%M%S).log"
trap collect_artifacts EXIT
exec > >(tee -a "$LOG_FILE") 2>&1

main_single
