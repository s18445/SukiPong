#!/usr/bin/env bash
set -euo pipefail

: "${KERNEL_DIR:?KERNEL_DIR is required}"

# This script runs standalone, so it cannot rely on Scripts/lib/cache.sh being
# sourced by the caller.
is_true() {
  case "${1,,}" in
    1|true|yes|on) return 0 ;;
    *) return 1 ;;
  esac
}

KERNEL_OUT="${KERNEL_OUT:-out}"
mkdir -p "$KERNEL_OUT"

JOBS="${JOBS:-$(( $(nproc) / 2 ))}"
[ "$JOBS" -ge 1 ] 2>/dev/null || JOBS=1

if [ -z "${MAKE_ARGS:-}" ]; then
  MAKE_ARGS="ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- CROSS_COMPILE_COMPAT=arm-linux-gnueabi- LLVM=1 LLVM_IAS=1 LD=ld.lld HOSTLD=ld.lld CC=clang CXX=clang++ HOSTCC=clang HOSTCXX=clang++ O=$KERNEL_OUT"
fi

cd "${KERNEL_DIR}"

defconfig_targets=()
defconfig_paths=()
if [ -n "${DEFCONFIG:-}" ]; then
  for def in ${DEFCONFIG}; do
    if echo "${def}" | grep -q '^/'; then
      def_path="${def#/}"
    else
      def_path="arch/arm64/configs/${def}"
    fi

    if [ ! -f "${def_path}" ]; then
      echo "Defconfig path not found: ${def_path}" >&2
      exit 1
    fi

    def_target="$(basename "${def_path}")"
    if [ "${def_path}" != "arch/arm64/configs/${def_target}" ]; then
      cp "${def_path}" "arch/arm64/configs/${def_target}"
    fi

    defconfig_targets+=("${def_target}")
    defconfig_paths+=("arch/arm64/configs/${def_target}")
  done
fi

if [ "${#defconfig_targets[@]}" -lt 1 ]; then
  echo "No defconfig provided" >&2
  exit 1
fi

frags=()
if [ -n "${DEFCONFIG_FRAGS:-}" ]; then
  for frag in ${DEFCONFIG_FRAGS}; do
    if [ -f "${frag}" ]; then
      frags+=("${frag}")
    elif [ -f "arch/arm64/configs/${frag}" ]; then
      frags+=("arch/arm64/configs/${frag}")
    else
      echo "Skipping missing defconfig fragment: ${frag}"
    fi
  done
fi

make ${MAKE_ARGS} "${defconfig_targets[0]}"

# Droidspaces (https://github.com/ravindu644/DroidSpaces): config side of
# support. The kABI patch fixes are applied earlier by add_droidspaces.sh;
# these options follow ravindu644/Droidspaces-OSS
# Documentation/Kernel-Configuration.md and are merged last so they win
# over the vendor fragments above.
if [ "${DROIDSPACES_SUPPORT:-false}" = "true" ]; then
  cat > "$KERNEL_OUT/droidspaces_gki.config" <<'EOF'
# Kernel configurations for full DroidSpaces support for GKI
# Source: ravindu644/Droidspaces-OSS Documentation/Kernel-Configuration.md

# IPC
CONFIG_SYSVIPC=y
CONFIG_POSIX_MQUEUE=y

# Namespaces
CONFIG_IPC_NS=y
CONFIG_PID_NS=y

# HW Access Support
CONFIG_DEVTMPFS=y

# Networking (Enhanced NAT support)
CONFIG_NETFILTER_XT_MATCH_ADDRTYPE=y

# macvlan network mode (--net=macvlan)
CONFIG_MACVLAN=y

# IPv6 in NAT mode (NAT66)
CONFIG_IP6_NF_NAT=y
CONFIG_IP6_NF_TARGET_MASQUERADE=y

# --- optional but recommended ---

# Fix for docker unsafe procfs error
CONFIG_USER_NS=y

# UFW support
CONFIG_NETFILTER_XT_TARGET_REJECT=y
CONFIG_NETFILTER_XT_TARGET_LOG=y
CONFIG_NETFILTER_XT_MATCH_RECENT=y

# Fail2ban support
CONFIG_IP_SET=y
CONFIG_IP_SET_HASH_IP=y
CONFIG_IP_SET_HASH_NET=y
CONFIG_NETFILTER_XT_SET=y

# xattr + posix acl on tmpfs (NixOS support)
CONFIG_TMPFS_POSIX_ACL=y
CONFIG_TMPFS_XATTR=y
EOF
  # Off by default: enabling these after boot breaks the prebuilt GKI vendor
  # modules (kABI), so opt in consciously (DROIDSPACES_RESOURCE_LIMITS).
  if [ "${DROIDSPACES_RESOURCE_LIMITS:-false}" = "true" ]; then
    cat >> "$KERNEL_OUT/droidspaces_gki.config" <<'EOF'

# CPU limit (--cpus) and process limit (--pids-limit)
CONFIG_CGROUP_SCHED=y
CONFIG_FAIR_GROUP_SCHED=y
CONFIG_CFS_BANDWIDTH=y
CONFIG_CGROUP_PIDS=y
EOF
  fi
fi

merge_frags=()
if [ "${#defconfig_paths[@]}" -gt 1 ]; then
  merge_frags+=("${defconfig_paths[@]:1}")
fi
if [ "${#frags[@]}" -gt 0 ]; then
  merge_frags+=("${frags[@]}")
fi
if [ "${DROIDSPACES_SUPPORT:-false}" = "true" ]; then
  # last = wins over earlier fragments
  merge_frags+=("$KERNEL_OUT/droidspaces_gki.config")
fi

if [ "${#merge_frags[@]}" -gt 0 ]; then
  if [ -x "scripts/kconfig/merge_config.sh" ]; then
    scripts/kconfig/merge_config.sh -m -O "$KERNEL_OUT" "$KERNEL_OUT/.config" "${merge_frags[@]}"
  else
    echo "merge_config.sh not found; cannot apply defconfig fragments" >&2
    exit 1
  fi
fi

EXTRA_CFG="$KERNEL_OUT/ci-extra.config"
: > "${EXTRA_CFG}"
echo "CONFIG_KSU=y" >> "${EXTRA_CFG}"

# Polly is optional. Use it when the compiler actually accepts every flag the
# kernel adds for CONFIG_LLVM_POLLY; otherwise turn it off and keep building
# instead of dying on an unknown -mllvm option.
if grep -q '^\(# \)\?CONFIG_LLVM_POLLY\b' "$KERNEL_OUT/.config"; then
  build_cc=""
  for make_arg in ${MAKE_ARGS:-}; do
    case "$make_arg" in
      CC=*) build_cc="${make_arg#CC=}" ;;
    esac
  done
  build_cc="${build_cc:-clang}"

  polly_flags=(
    -mllvm -polly
    -mllvm -polly-run-inliner
    -mllvm -polly-ast-use-context
    -mllvm -polly-detect-keep-going
    -mllvm -polly-invariant-load-hoisting
    -mllvm -polly-vectorizer=stripmine
  )

  # Mirror the Makefile's version gate for the newer Polly passes.
  cc_ver=$(scripts/cc-version.sh $build_cc 2>/dev/null | awk '{print $2}')
  case "$cc_ver" in ''|*[!0-9]*) cc_ver=0 ;; esac
  if [ "$cc_ver" -gt 130000 ]; then
    polly_flags+=(
      -mllvm -polly-loopfusion-greedy=1
      -mllvm -polly-reschedule=1
      -mllvm -polly-postopts=1
      -mllvm -polly-num-threads=0
      -mllvm -polly-omp-backend=LLVM
      -mllvm -polly-scheduling=dynamic
      -mllvm -polly-scheduling-chunksize=1
    )
  else
    polly_flags+=(-mllvm -polly-opt-fusion=max)
  fi

  if printf 'int main(void){return 0;}\n' \
       | $build_cc "${polly_flags[@]}" -x c -c - -o /dev/null \
         >/dev/null 2>&1; then
    echo "LLVM Polly is available; enabling CONFIG_LLVM_POLLY"
    echo "CONFIG_LLVM_POLLY=y" >> "${EXTRA_CFG}"
  else
    echo "LLVM Polly is unavailable; disabling CONFIG_LLVM_POLLY"
    echo "# CONFIG_LLVM_POLLY is not set" >> "${EXTRA_CFG}"
  fi
fi

KSU_KCONFIG=""
if [ -f "common/drivers/kernelsu/Kconfig" ]; then
  KSU_KCONFIG="common/drivers/kernelsu/Kconfig"
elif [ -f "drivers/kernelsu/Kconfig" ]; then
  KSU_KCONFIG="drivers/kernelsu/Kconfig"
fi

HOOK_BACKEND="${KSU_HOOK_BACKEND:-auto}"
HOOK_BACKEND="${HOOK_BACKEND,,}"
HOOK_BACKEND="${HOOK_BACKEND//-/_}"
if [ "$HOOK_BACKEND" = "auto" ]; then
  if [ "${SUSFS_SUPPORT:-false}" = "true" ]; then
    HOOK_BACKEND="susfs_inline"
  else
    case "${KSU_VARIANT:-sukisu}" in
      sukisu)
        if [ -n "$KSU_KCONFIG" ] && grep -q '^config KSU_HACK_ARM64_BRANCH_LINK$' "$KSU_KCONFIG"; then
          HOOK_BACKEND="branch_link"
        else
          HOOK_BACKEND="kprobes"
        fi
        ;;
      finasu|bakasu)
        HOOK_BACKEND="tracepoint"
        ;;
    esac
  fi
fi
echo "Hook backend: $HOOK_BACKEND (${KSU_VARIANT:-sukisu})"

case "$HOOK_BACKEND" in
  susfs_inline)
    if [ "${SUSFS_SUPPORT:-false}" != "true" ]; then
      echo "KSU_HOOK_BACKEND=susfs_inline requires SUSFS_SUPPORT=true" >&2
      exit 1
    fi
    ;;
  tracepoint)
    if [ "${KSU_VARIANT:-sukisu}" = "sukisu" ]; then
      echo "KSU_HOOK_BACKEND=tracepoint is not supported by SukiSU" >&2
      exit 1
    elif [ "${KSU_VARIANT:-sukisu}" = "bakasu" ] && [ "${SUSFS_SUPPORT:-false}" = "true" ]; then
      echo "KSU_HOOK_BACKEND=tracepoint requires SUSFS_SUPPORT=false for BakaSU" >&2
      exit 1
    fi
    ;;
  manual)
    if [ "${KSU_VARIANT:-sukisu}" != "bakasu" ] || [ "${SUSFS_SUPPORT:-false}" = "true" ]; then
      echo "KSU_HOOK_BACKEND=manual requires KSU_VARIANT=bakasu and SUSFS_SUPPORT=false" >&2
      exit 1
    fi
    ;;
  branch_link|tamper_syscall_table)
    if [ "${KSU_VARIANT:-sukisu}" != "sukisu" ] || [ "${SUSFS_SUPPORT:-false}" = "true" ]; then
      echo "KSU_HOOK_BACKEND=$HOOK_BACKEND requires KSU_VARIANT=sukisu and SUSFS_SUPPORT=false" >&2
      exit 1
    fi
    if [ "$HOOK_BACKEND" = "branch_link" ]; then
      hook_symbol=KSU_HACK_ARM64_BRANCH_LINK
    else
      hook_symbol=KSU_TAMPER_SYSCALL_TABLE
    fi
    if [ -z "$KSU_KCONFIG" ] || ! grep -q "^config ${hook_symbol}$" "$KSU_KCONFIG"; then
      echo "KSU_HOOK_BACKEND=$HOOK_BACKEND is not supported by this SukiSU ref (missing CONFIG_${hook_symbol})" >&2
      exit 1
    fi
    ;;
  kprobes)
    if [ "${KSU_VARIANT:-sukisu}" != "sukisu" ] || [ "${SUSFS_SUPPORT:-false}" = "true" ]; then
      echo "KSU_HOOK_BACKEND=kprobes requires KSU_VARIANT=sukisu and SUSFS_SUPPORT=false" >&2
      exit 1
    fi
    if [ -z "$KSU_KCONFIG" ] || grep -q '^config KSU_HACK_ARM64_BRANCH_LINK$' "$KSU_KCONFIG"; then
      echo "KSU_HOOK_BACKEND=kprobes is only supported by SukiSU main" >&2
      exit 1
    fi
    ;;
  *)
    echo "Unknown KSU_HOOK_BACKEND=$HOOK_BACKEND" >&2
    exit 1
    ;;
esac

if [ "${SUSFS_SUPPORT:-false}" = "true" ]; then
  # SUSFS feature layer plus the common dependency. The hook-backend block
  # below selects SUSFS Inline or (for FinaSU) Tracepoint explicitly.
  echo "CONFIG_THREAD_INFO_IN_TASK=y" >> "${EXTRA_CFG}"
  echo "CONFIG_KSU_SUSFS=y" >> "${EXTRA_CFG}"
fi

case "$HOOK_BACKEND" in
  susfs_inline)
    case "${KSU_VARIANT:-sukisu}" in
      sukisu) echo "CONFIG_KSU_SUSFS_INLINE_HOOK=y" >> "${EXTRA_CFG}" ;;
      finasu) echo "CONFIG_KSU_HOOK_SUSFS_INLINE=y" >> "${EXTRA_CFG}" ;;
      bakasu)
        # CONFIG_KSU_SUSFS=y is BakaSU's SUSFS Inline choice entry.
        echo "# CONFIG_KSU_MANUAL_HOOK is not set" >> "${EXTRA_CFG}"
        echo "# CONFIG_KSU_TRACEPOINT_HOOK is not set" >> "${EXTRA_CFG}"
        ;;
    esac
    ;;
  tracepoint)
    if [ "${KSU_VARIANT:-sukisu}" = "finasu" ]; then
      echo "CONFIG_KSU_TRACEPOINT_HOOK=y" >> "${EXTRA_CFG}"
      echo "# CONFIG_KSU_HOOK_SUSFS_INLINE is not set" >> "${EXTRA_CFG}"
    else
      echo "CONFIG_KSU_TRACEPOINT_HOOK=y" >> "${EXTRA_CFG}"
      echo "# CONFIG_KSU_MANUAL_HOOK is not set" >> "${EXTRA_CFG}"
      echo "# CONFIG_KSU_SUSFS is not set" >> "${EXTRA_CFG}"
    fi
    ;;
  manual)
    echo "CONFIG_KSU_MANUAL_HOOK=y" >> "${EXTRA_CFG}"
    echo "# CONFIG_KSU_TRACEPOINT_HOOK is not set" >> "${EXTRA_CFG}"
    echo "# CONFIG_KSU_SUSFS is not set" >> "${EXTRA_CFG}"
    # BakaSU rejects the LSM auto setuid/initrc hooks on kernel 6.8+.
    echo "# CONFIG_KSU_MANUAL_HOOK_AUTO_SETUID_HOOK is not set" >> "${EXTRA_CFG}"
    echo "# CONFIG_KSU_MANUAL_HOOK_AUTO_INITRC_HOOK is not set" >> "${EXTRA_CFG}"
    ;;
  branch_link)
    echo "CONFIG_KSU_HACK_ARM64_BRANCH_LINK=y" >> "${EXTRA_CFG}"
    echo "# CONFIG_KSU_TAMPER_SYSCALL_TABLE is not set" >> "${EXTRA_CFG}"
    echo "# CONFIG_KSU_SUSFS is not set" >> "${EXTRA_CFG}"
    ;;
  tamper_syscall_table)
    echo "CONFIG_KSU_TAMPER_SYSCALL_TABLE=y" >> "${EXTRA_CFG}"
    echo "# CONFIG_KSU_HACK_ARM64_BRANCH_LINK is not set" >> "${EXTRA_CFG}"
    echo "# CONFIG_KSU_SUSFS is not set" >> "${EXTRA_CFG}"
    ;;
  kprobes)
    echo "CONFIG_KPROBES=y" >> "${EXTRA_CFG}"
    echo "CONFIG_KRETPROBES=y" >> "${EXTRA_CFG}"
    echo "# CONFIG_KSU_SUSFS is not set" >> "${EXTRA_CFG}"
    ;;
esac

# FinaSU built-in: Kconfig depends on KPROBES and EXT4_FS, and the preinit
# runner needs the installed UAPI headers.
if [ "${KSU_VARIANT:-sukisu}" = "finasu" ]; then
  echo "CONFIG_KPROBES=y" >> "${EXTRA_CFG}"
  echo "CONFIG_KRETPROBES=y" >> "${EXTRA_CFG}"
  echo "CONFIG_EXT4_FS=y" >> "${EXTRA_CFG}"
  echo "CONFIG_HEADERS_INSTALL=y" >> "${EXTRA_CFG}"
fi

if [ "${KPM_SUPPORT:-false}" = "true" ]; then
  echo "CONFIG_KPM=y" >> "${EXTRA_CFG}"
fi

# KALLSYMS_ALL is enabled by default for every root variant (SukiSU, BakaSU and
# FinaSU; FinaSU built-in requires it). CONFIG_KALLSYMS itself is always left
# enabled because KernelPatch and BakaSU need the symbol table. Set
# KALLSYMS_ALL=false for a leaner non-GKI build (not supported by FinaSU).
if is_true "${KALLSYMS_ALL:-true}"; then
  echo "CONFIG_KALLSYMS=y" >> "${EXTRA_CFG}"
  echo "CONFIG_KALLSYMS_ALL=y" >> "${EXTRA_CFG}"
else
  echo "# CONFIG_KALLSYMS_ALL is not set" >> "${EXTRA_CFG}"
fi

if [ "${BBG_SUPPORT:-false}" = "true" ]; then
  echo "CONFIG_BBG=y" >> "${EXTRA_CFG}"
fi

if [ "${AMNEZIAWG_SUPPORT:-false}" = "true" ]; then
  echo "CONFIG_AMNEZIAWG=y" >> "${EXTRA_CFG}"
fi

cat "${EXTRA_CFG}" >> "$KERNEL_OUT/.config"
make ${MAKE_ARGS} olddefconfig

# olddefconfig silently drops a symbol whose dependencies aren't met.
if ! grep -q '^CONFIG_KSU=y' "$KERNEL_OUT/.config"; then
  echo "CONFIG_KSU=y did not survive olddefconfig" >&2
  echo "Check CONFIG_KPROBES, CONFIG_EXT4_FS and CONFIG_SECURITY_SELINUX." >&2
  exit 1
fi

if [ "${SUSFS_SUPPORT:-false}" = "true" ] \
    && ! grep -q '^CONFIG_KSU_SUSFS=y' "$KERNEL_OUT/.config"; then
  echo "CONFIG_KSU_SUSFS=y did not survive olddefconfig" >&2
  if [ "${KSU_VARIANT:-sukisu}" = "sukisu" ]; then
    echo "SukiSU main has no CONFIG_KSU_SUSFS; use SUKISU_REF=builtin-new or SUSFS_SUPPORT=false." >&2
  fi
  exit 1
fi

# Verify the selected hook backend survived olddefconfig.
case "$HOOK_BACKEND" in
  susfs_inline)
    case "${KSU_VARIANT:-sukisu}" in
      sukisu)
        if grep -q '^config KSU_SUSFS_INLINE_HOOK$' "$KSU_KCONFIG" 2>/dev/null \
            && ! grep -q '^CONFIG_KSU_SUSFS_INLINE_HOOK=y' "$KERNEL_OUT/.config"; then
          echo "CONFIG_KSU_SUSFS_INLINE_HOOK=y did not survive olddefconfig (SukiSU SUSFS Inline)" >&2
          exit 1
        fi
        ;;
      finasu)
        if ! grep -q '^CONFIG_KSU_HOOK_SUSFS_INLINE=y' "$KERNEL_OUT/.config"; then
          echo "CONFIG_KSU_HOOK_SUSFS_INLINE=y did not survive olddefconfig (FinaSU SUSFS Inline)" >&2
          exit 1
        fi
        ;;
      bakasu)
        if grep -q '^CONFIG_KSU_MANUAL_HOOK=y' "$KERNEL_OUT/.config" \
            || grep -q '^CONFIG_KSU_TRACEPOINT_HOOK=y' "$KERNEL_OUT/.config"; then
          echo "BakaSU selected Tracepoint/Manual instead of SUSFS Inline" >&2
          exit 1
        fi
        ;;
    esac
    ;;
  tracepoint)
    if ! grep -q '^CONFIG_KSU_TRACEPOINT_HOOK=y' "$KERNEL_OUT/.config"; then
      echo "CONFIG_KSU_TRACEPOINT_HOOK=y did not survive olddefconfig (KSU_HOOK_BACKEND=tracepoint)" >&2
      exit 1
    fi
    if [ "${KSU_VARIANT:-sukisu}" = "finasu" ] \
        && grep -q '^CONFIG_KSU_HOOK_SUSFS_INLINE=y' "$KERNEL_OUT/.config"; then
      echo "FinaSU selected SUSFS Inline instead of Tracepoint" >&2
      exit 1
    fi
    if [ "${KSU_VARIANT:-sukisu}" = "bakasu" ] \
        && { grep -q '^CONFIG_KSU_MANUAL_HOOK=y' "$KERNEL_OUT/.config" \
          || grep -q '^CONFIG_KSU_SUSFS=y' "$KERNEL_OUT/.config"; }; then
      echo "BakaSU selected Manual/SUSFS instead of Tracepoint" >&2
      exit 1
    fi
    ;;
  manual)
    if ! grep -q '^CONFIG_KSU_MANUAL_HOOK=y' "$KERNEL_OUT/.config"; then
      echo "CONFIG_KSU_MANUAL_HOOK=y did not survive olddefconfig (KSU_HOOK_BACKEND=manual)" >&2
      exit 1
    fi
    if grep -q '^CONFIG_KSU_TRACEPOINT_HOOK=y' "$KERNEL_OUT/.config" \
        || grep -q '^CONFIG_KSU_SUSFS=y' "$KERNEL_OUT/.config"; then
      echo "BakaSU selected Tracepoint/SUSFS instead of Manual" >&2
      exit 1
    fi
    ;;
  branch_link)
    if ! grep -q '^CONFIG_KSU_HACK_ARM64_BRANCH_LINK=y' "$KERNEL_OUT/.config"; then
      echo "CONFIG_KSU_HACK_ARM64_BRANCH_LINK=y did not survive olddefconfig (KSU_HOOK_BACKEND=branch_link)" >&2
      exit 1
    fi
    ;;
  tamper_syscall_table)
    if ! grep -q '^CONFIG_KSU_TAMPER_SYSCALL_TABLE=y' "$KERNEL_OUT/.config"; then
      echo "CONFIG_KSU_TAMPER_SYSCALL_TABLE=y did not survive olddefconfig (KSU_HOOK_BACKEND=tamper_syscall_table)" >&2
      exit 1
    fi
    ;;
  kprobes)
    if ! grep -q '^CONFIG_KPROBES=y' "$KERNEL_OUT/.config"; then
      echo "CONFIG_KPROBES=y did not survive olddefconfig (KSU_HOOK_BACKEND=kprobes)" >&2
      exit 1
    fi
    ;;
esac

if [ "${KPM_SUPPORT:-false}" = "true" ] && ! grep -q '^CONFIG_KPM=y' "$KERNEL_OUT/.config"; then
  echo "CONFIG_KPM=y did not survive olddefconfig" >&2
  exit 1
fi

# FinaSU built-in dependencies. CONFIG_KSU=y and KALLSYMS_ALL are checked
# above; these are the extra options the driver and preinit runner need.
if [ "${KSU_VARIANT:-sukisu}" = "finasu" ]; then
  for sym in CONFIG_KPROBES CONFIG_EXT4_FS CONFIG_HEADERS_INSTALL; do
    if ! grep -q "^${sym}=y" "$KERNEL_OUT/.config"; then
      echo "${sym}=y did not survive olddefconfig (FinaSU built-in)" >&2
      exit 1
    fi
  done
  if [ "${SUSFS_SUPPORT:-false}" = "true" ] && ! grep -q '^CONFIG_THREAD_INFO_IN_TASK=y' "$KERNEL_OUT/.config"; then
    echo "CONFIG_THREAD_INFO_IN_TASK=y did not survive olddefconfig (FinaSU SUSFS)" >&2
    exit 1
  fi
fi

# Verify the requested KALLSYMS_ALL state after olddefconfig.
if is_true "${KALLSYMS_ALL:-true}"; then
  for sym in CONFIG_KALLSYMS CONFIG_KALLSYMS_ALL; do
    if ! grep -q "^${sym}=y" "$KERNEL_OUT/.config"; then
      echo "${sym}=y did not survive olddefconfig (KALLSYMS_ALL=true)" >&2
      exit 1
    fi
  done
elif grep -q '^CONFIG_KALLSYMS_ALL=y' "$KERNEL_OUT/.config"; then
  echo "CONFIG_KALLSYMS_ALL should be disabled but survived olddefconfig" >&2
  echo "Check for another option that selects KALLSYMS_ALL." >&2
  exit 1
fi

# olddefconfig silently drops a symbol whose dependencies aren't met
if [ "${AMNEZIAWG_SUPPORT:-false}" = "true" ] && ! grep -q '^CONFIG_AMNEZIAWG=y' "$KERNEL_OUT/.config"; then
  echo "CONFIG_AMNEZIAWG=y did not survive olddefconfig" >&2
  exit 1
fi

# Same rule for the merged Droidspaces fragment: required symbols fail the
# build, optional ones only warn (mirrors Volcanic-Kernel build_bakapong.sh)
if [ "${DROIDSPACES_SUPPORT:-false}" = "true" ]; then
  DROIDSPACES_REQUIRED="SYSVIPC POSIX_MQUEUE IPC_NS PID_NS DEVTMPFS NETFILTER_XT_MATCH_ADDRTYPE"
  missing_req=0
  while IFS='=' read -r sym _; do
    grep -q "^${sym}=y" "$KERNEL_OUT/.config" && continue
    if [[ " $DROIDSPACES_REQUIRED " == *" ${sym#CONFIG_} "* ]]; then
      echo "Droidspaces: required ${sym}=y did not survive olddefconfig" >&2
      missing_req=1
    else
      echo "Droidspaces: optional ${sym}=y did not survive olddefconfig (continuing)"
    fi
  done < <(grep '^CONFIG_' "$KERNEL_OUT/droidspaces_gki.config")
  if [ "$missing_req" -ne 0 ]; then
    echo "Fix: the kernel is missing Kconfig dependencies for those options." >&2
    echo "If SYSVIPC/POSIX_MQUEUE drop, check that add_droidspaces.sh ran" >&2
    echo "(DROIDSPACES_SUPPORT=true) before this build." >&2
    exit 1
  fi
fi
[ -f scripts/setlocalversion ] && sed -i 's/-dirty//g' scripts/setlocalversion || true

if [ "${KSU_VARIANT:-sukisu}" = "finasu" ]; then
  # FinaSU's preinit runner compiles against the installed UAPI headers under
  # $(objtree)/usr/include. Generate them now; the Kbuild otherwise silently
  # disables preinit (and with KSU_REQUIRE_PREINIT=1, fails instead).
  echo "Installing UAPI headers for FinaSU preinit runner"
  make ${MAKE_ARGS} headers_install
  make -j"${JOBS}" ${MAKE_ARGS} KSU_REQUIRE_PREINIT=1 Image KCFLAGS="-Wno-error"
else
  make -j"${JOBS}" ${MAKE_ARGS} Image KCFLAGS="-Wno-error"
fi
