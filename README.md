**AI slop has assisted in making this project but the results have been tested manually to ensure functionality**

# SukiPong

Rooted kernel for the **Nothing Phone (2)** (Pong) on **LineageOS**, with [SukiSU Nova](https://github.com/SukiSU-Nova/SukiSU-Nova) root (default), [BakaSU](https://github.com/Baka-SU/BakaSU), or [FinaSU](https://github.com/LyraVoid/FinaSU) as opt-in alternatives, plus [SUSFS](https://gitlab.com/simonpunk/susfs4ksu) hiding built in. Built locally on **Arch Linux** from the [Pong-Development kernel source](https://github.com/Pong-Development/kernel_nothing_sm8475).

## Features

- **[SukiSU Nova](https://github.com/SukiSU-Nova/SukiSU-Nova)**: KernelSU-based root. This is the default.
- **[BakaSU](https://github.com/Baka-SU/BakaSU)** (optional): alternative kernel-level root (formerly ReSukiSU). Select it with `KSU_VARIANT=bakasu`.
- **[FinaSU](https://github.com/LyraVoid/FinaSU)** (optional): KernelSU-based root with built-in FolkZygisk, Sui (Shizuku), SUSFS, and module system. Select it with `KSU_VARIANT=finasu`.
- **[KPM](https://github.com/SukiSU-Nova/SukiSU_KernelPatch_patch)** (optional, off by default): SukiSU kernel-module support. Requires SukiSU plus a KernelPatch-patched boot image; `KPM_SUPPORT=true` does both during the build.
- **[SUSFS](https://gitlab.com/simonpunk/susfs4ksu)**: hides root from banking apps, games and integrity checks.
- **[AmneziaWG](https://docs.amnezia.org/documentation/amnezia-wg/)**: WireGuard with disguised packets, built into the kernel next to WireGuard. In the AmneziaWG app, *Settings → Use kernel module* (needs root) then runs tunnels in the kernel instead of userspace. Use [erophey7's fork](https://github.com/erophey7/amneziawg-android/releases/latest) for this: the official app fails with "Required tools unavailable" when a tunnel starts in kernel mode ([amneziawg-android#22](https://github.com/amnezia-vpn/amneziawg-android/issues/22), fixed in [#89](https://github.com/amnezia-vpn/amneziawg-android/pull/89), not merged yet).
- **[Droidspaces](https://github.com/ravindu644/DroidSpaces)**: run Linux distro containers (Ubuntu, Debian, Arch, NixOS…) directly on the phone. On by default (`DROIDSPACES_SUPPORT=false` disables it; kernels 5.4+), using the [Droidspaces-OSS](https://github.com/ravindu644/Droidspaces-OSS) GKI procedure so prebuilt vendor modules keep loading.
- **[BaseBandGuard](https://github.com/vc-teahouse/Baseband-guard)** (optional, off by default): stops apps and modules from touching critical partitions. It may bootloop together with BakaSU/SUSFS.

## Install

1. Download one zip from [Releases](../../releases):

   | Zip | AmneziaWG | Droidspaces |
   |---|---|---|
   | `SukiPong-LineageOS.zip` | | |
   | `SukiPong-LineageOS-AWG.zip` | ✓ | |
   | `SukiPong-LineageOS-DS.zip` | | ✓ |
   | `SukiPong-LineageOS-AWG-DS.zip` | ✓ | ✓ |

   All of them have SukiSU Nova and SUSFS. BakaSU, FinaSU and KPM builds are not part
   of the release matrix; build them yourself with `KSU_VARIANT=bakasu`, `KSU_VARIANT=finasu`, or
   `KPM_SUPPORT=true` (see below).
2. Boot into recovery (TWRP / OrangeFox).
3. Flash the zip and reboot.
4. Install the manager that matches the root implementation: the
   [SukiSU Nova Manager](https://github.com/SukiSU-Nova/SukiSU-Nova/releases/latest)
   for SukiSU builds, the [BakaSU Manager](https://bakasu.org) for BakaSU
   builds, or the [FinaSU Manager](https://github.com/LyraVoid/FinaSU/releases/latest)
   for FinaSU builds.

Each build also writes a `SukiPong-<type>-boot.img` for fastboot. With an
unlocked bootloader you can flash that instead of the zip:

```bash
fastboot flash boot SukiPong-LineageOS-boot.img
```

> **Warning:** Back up your boot image first. The bootloader must be unlocked. Use at your own risk.

## Build it yourself (Arch Linux)

GitHub Actions is no longer used. The build runs on your machine and expects
Arch Linux or an Arch derivative (CachyOS, EndeavourOS, …).

### Requirements

- x86_64 Arch Linux / CachyOS
- ~40 GB free disk space, 16 GB RAM recommended (full LTO + KASAN is heavy)
- `git`, `curl`, `clang`, `lld`, `ccache`, `bc`, `bison`, `flex`, `libelf`,
  `openssl`, `zip`, `cpio`, `python`, `perl`, `pahole`, `lz4`, `rsync`,
  `android-tools` (for `mkbootimg`, `unpack_bootimg`)

Install everything with:

```bash
INSTALL_DEPS=true ./build.sh
```

### Build

```bash
./build.sh                                    # SukiSU Nova (default): SUSFS + Droidspaces
AMNEZIAWG_SUPPORT=true ./build.sh             # + AmneziaWG
DROIDSPACES_SUPPORT=false ./build.sh          # without Droidspaces
AMNEZIAWG_SUPPORT=true DROIDSPACES_SUPPORT=false ./build.sh
BUILD_ALL=true ./build.sh                     # the four release variants

KSU_VARIANT=bakasu ./build.sh                 # BakaSU instead of SukiSU Nova
KSU_VARIANT=finasu ./build.sh                 # FinaSU instead of SukiSU Nova
KPM_SUPPORT=true ./build.sh                   # SukiSU Nova + KPM
KPM_SUPPORT=true BUILD_ALL=true ./build.sh
```

BakaSU/FinaSU/KPM names get a `-BakaSU`/`-FinaSU`/`-KPM` suffix unless you set `KERNEL_TYPE`
yourself, so they never overwrite the default SukiSU release zips.

Zips are written to `dist/SukiPong-<type>.zip`, and a fastboot-flashable
`dist/SukiPong-<type>-boot.img` is produced next to each zip. A build log, the
`.config` and any `.rej` files are kept in `dist/` when a build fails.

The `boot.img` is the built kernel repacked into the stock LineageOS boot image
for the latest `LINEAGEOS_DEVICE` build, so the ramdisk, cmdline and header
version match the ROM. The stock image is downloaded once per LineageOS build
and cached in `.cache/stock/`; `STOCK_BOOT_IMG=/path/to/boot.img` uses a local
copy instead. The stock kernel is replaced and the image is written as-is. The
vbmeta partition is still signed by LineageOS, so flashing a modified boot image
needs an unlocked bootloader or a vbmeta with verification disabled (the
AnyKernel3 zip patches that flag for you).

`BUILD_ALL=true` is an explicit matrix and always builds the four release
variants (`LineageOS`, `-AWG`, `-DS`, `-AWG-DS`), so its `LineageOS` zip is the
no-Droidspaces build. A plain `./build.sh` follows the defaults above.

### Configuration

Everything is an environment variable. You can also copy
`build.env.example` to `build.env`; `build.sh` reads it automatically, and
variables already exported in the shell win over the file.

| Variable | Default | Purpose |
|---|---|---|
| `KERNEL_REPO` | `https://github.com/Pong-Development/kernel_nothing_sm8475` | Kernel source repo |
| `KERNEL_BRANCH` | empty | Kernel ref (empty = latest) |
| `KERNEL_DEFCONFIG` | `gki_defconfig` | Defconfig(s) |
| `EXTRA_CONFIGS` | `vendor/waipio_GKI.config vendor/nothing/waipio_GKI.config vendor/debugfs.config` | Config fragments |
| `EXTRA_PATCHES_DIR` | empty | Extra patch directory |
| `SUSFS_SUPPORT` | `true` | Apply SUSFS |
| `SUSFS_REPO` | `https://gitlab.com/simonpunk/susfs4ksu.git` | SUSFS source repo |
| `SUSFS_BRANCH` | `gki-android13-5.10` | SUSFS patch branch |
| `SUSFS_REF` | empty (= `SUSFS_BRANCH`) | SUSFS ref |
| `SUSFS_REPO_FALLBACK` | `https://github.com/guruji-byte/susfs4ksu.git` | Fallback mirror |
| `SUSFS_FORCE` | `false` | Ignore patch failures |
| `BBG_SUPPORT` | `false` | Enable Baseband-guard |
| `BBG_REF` | empty | Baseband-guard ref |
| `BBG_REPO` | `https://github.com/vc-teahouse/Baseband-guard.git` | Baseband-guard source |
| `BAKASU_REF` | empty | BakaSU ref |
| `BAKASU_REPO` | `https://github.com/Baka-SU/BakaSU.git` | BakaSU source |
| `FINASU_REF` | empty | FinaSU ref |
| `FINASU_REPO` | `https://github.com/LyraVoid/FinaSU.git` | FinaSU source |
| `KSU_VARIANT` | `sukisu` | Root variant (`sukisu`/`bakasu`/`finasu`) |
| `KSU_HOOK_BACKEND` | `auto` | Hook backend override (see below) |
| `SUKISU_REF` | `builtin-new` | SukiSU ref |
| `SUKISU_REPO` | `https://github.com/SukiSU-Nova/SukiSU-Nova.git` | SukiSU source |
| `KPM_SUPPORT` | `false` | Enable KPM (SukiSU only) |
| `KPM_KP_VERSION` | `0.14.0` | KernelPatch version |
| `KPM_KPTOOLS` | empty | Local `kptools-linux` |
| `KPM_KPIMG` | empty | Local `kpimg` |
| `KPM_KPTOOLS_URL` | empty | `kptools-linux` URL override |
| `KPM_KPIMG_URL` | empty | `kpimg` URL override |
| `KPM_SUPERKEY` | empty (random) | KernelPatch superkey |
| `KALLSYMS_ALL` | `true` | Enable `CONFIG_KALLSYMS_ALL` |
| `KPM_KALLSYMS_ALL` | (= `KALLSYMS_ALL`) | Legacy alias |
| `AMNEZIAWG_SUPPORT` | `false` | Enable AmneziaWG |
| `AMNEZIAWG_REF` | empty | AmneziaWG ref |
| `AMNEZIAWG_REPO` | `https://github.com/amnezia-vpn/amneziawg-linux-kernel-module.git` | AmneziaWG source |
| `DROIDSPACES_SUPPORT` | `true` | Enable Droidspaces |
| `DROIDSPACES_REF` | empty | Droidspaces ref |
| `DROIDSPACES_SYSVIPC_PATCH` | `001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch` | SYSVIPC kABI patch |
| `DROIDSPACES_RESOURCE_LIMITS` | `false` | CPU/PID limits (kABI-unsafe) |
| `DROIDSPACES_REPO` | `https://github.com/ravindu644/Droidspaces-OSS.git` | Droidspaces source |
| `BOOT_IMG_SUPPORT` | `true` | Build flashable `boot.img` |
| `STOCK_BOOT_IMG` | empty | Local stock `boot.img` |
| `LINEAGEOS_DEVICE` | `Pong` | LineageOS device |
| `BOOT_IMG_URL` | empty | Stock `boot.img` URL |
| `KERNEL_TYPE` | `LineageOS` | Artifact label |
| `BUILD_ALL` | `false` | Build all variants |
| `INSTALL_DEPS` | `false` | Install dependencies |
| `CHECK_ONLY` | `false` | Check updates, then exit |
| `OFFLINE` | `false` | No network access |
| `REFRESH` | `false` | Force refetch |
| `CLEAN_OUT` | `false` | Clear build output |
| `CLEAN_CACHE` | `false` | Clear source cache |
| `KEEP_OUT` | `false` | Keep `out/` across changes |
| `JOBS` | `nproc/2` | Parallel make jobs |
| `CCACHE_MAXSIZE` | `15G` | ccache size |
| `CCACHE_DIR` | `.cache/ccache` | ccache directory |
| `CACHE_DIR` | `.cache/` | Cache directory (`SUKIPONG_CACHE` alias) |
| `DIST_DIR` | `dist/` | Artifact output directory |
| `AK3_REPO` | `https://github.com/osm0sis/AnyKernel3.git` | AnyKernel3 source |
| `AK3_REF` | empty | AnyKernel3 ref |

The `BAKASU_REF` variable picks the BakaSU version. Leave it empty for the
latest commit of the default branch, or set a tag or commit to pin one, e.g.
if a BakaSU update stops building with SUSFS.

The `FINASU_REF` variable picks the FinaSU version. Leave it empty for the
latest commit of the `dev` branch, or set a tag or commit to pin one.

### SukiSU Nova

SukiSU Nova is the default root implementation
([SukiSU Nova](https://github.com/SukiSU-Nova/SukiSU-Nova)). Use
`KSU_VARIANT=bakasu` to build BakaSU instead. `SUKISU_REF` selects the branch,
tag or commit and defaults to `builtin-new`, which carries both KPM and the
`CONFIG_KSU_SUSFS` options used by the SUSFS patch. Set `SUKISU_REF=main` only
if you disable SUSFS (`SUSFS_SUPPORT=false`); `main` uses kprobes and has no
SUSFS Kconfig. A build that asks for SUSFS with a ref that lacks
`CONFIG_KSU_SUSFS` fails with a clear message instead of silently dropping it.
When SUSFS is enabled, SukiSU uses its SUSFS Inline hook backend
(`CONFIG_KSU_SUSFS_INLINE_HOOK=y`). Without SUSFS, `builtin-new` uses the ARM64
branch-link backend and `main` uses kprobes. Override the backend with
`KSU_HOOK_BACKEND` (see [Hook backend](#hook-backend)).

```bash
./build.sh
KSU_VARIANT=bakasu ./build.sh
SUSFS_SUPPORT=false SUKISU_REF=main ./build.sh
```

### BakaSU

BakaSU is an alternative KernelSU-based root implementation
([BakaSU](https://github.com/Baka-SU/BakaSU)). Use `KSU_VARIANT=bakasu` to build
it instead of SukiSU Nova. When SUSFS is enabled, the build selects BakaSU's SUSFS
Inline hook (`CONFIG_KSU_SUSFS=y`) instead of its Tracepoint or Manual hook.
With `SUSFS_SUPPORT=false`, BakaSU uses Tracepoint unless
`KSU_HOOK_BACKEND=manual` is set.

### FinaSU

FinaSU is an alternative KernelSU-based root implementation
([FinaSU](https://github.com/LyraVoid/FinaSU)). Use `KSU_VARIANT=finasu` to build
FinaSU instead of SukiSU Nova. `FINASU_REF` selects the branch, tag or commit and
defaults to `dev`. FinaSU includes built-in FolkZygisk (Zygisk engine), Sui (Shizuku
API), SUSFS support, and a module system.

`Scripts/add_finasu.sh` copies FinaSU's `kernel/` into `drivers/kernelsu` and
forces `CONFIG_KSU=y`, so the manager reports **Built-In** rather than LKM. The
build also enables the options a built-in FinaSU needs (`KPROBES`, `EXT4_FS`,
`HEADERS_INSTALL`, `KALLSYMS_ALL`, and `THREAD_INFO_IN_TASK` for SUSFS), installs
the UAPI headers for the preinit runner, and passes `KSU_REQUIRE_PREINIT=1`.
Built-in FinaSU uses the SUSFS Inline syscall backend by default when SUSFS is
enabled (`CONFIG_KSU_HOOK_SUSFS_INLINE=y`), and the Tracepoint backend when
`SUSFS_SUPPORT=false`. SUSFS Inline is the default hook backend for all three
root variants whenever SUSFS is enabled; `KSU_HOOK_BACKEND=tracepoint` selects
FinaSU's Tracepoint backend even with SUSFS enabled.

The kernel trusts the official FinaSU manager signing certificate by default, so
the [FinaSU Manager](https://github.com/LyraVoid/FinaSU/releases/latest) reports
**Working**. If you use a re-signed manager, pass `FINASU_MANAGER_APK=/path/to/manager.apk`
(or `FINASU_MANAGER_SIZE`/`FINASU_MANAGER_HASH`). A manager whose signature is not
compiled in still gets root from the persisted allowlist, but shows *Not
installed* and cannot manage grants.

FinaSU built-in requires `KALLSYMS_ALL=true` (the default) and is rejected
together with KPM. FinaSU numbers its kernel `30000 + commit count`; the cache
clone is shallow, so the script fetches the full history once and later updates
stay incremental (offline builds keep the cached count). SUSFS is applied with
the same kernel-side patch as the other roots; if your `FINASU_REF` diverges
enough that the patch does not apply, set `SUSFS_SUPPORT=false` (or
`SUSFS_FORCE=true` to continue past rejects).

```bash
KSU_VARIANT=finasu ./build.sh
FINASU_REF=dev KSU_VARIANT=finasu ./build.sh
SUSFS_SUPPORT=false KSU_VARIANT=finasu ./build.sh
```

### Hook backend

`KSU_HOOK_BACKEND` selects the root hook backend. The default `auto` uses SUSFS
Inline whenever `SUSFS_SUPPORT=true`; with `SUSFS_SUPPORT=false` it uses
branch-link for SukiSU `builtin-new`, kprobes for SukiSU `main`, and Tracepoint
for BakaSU/FinaSU. Hyphenated aliases such as `susfs-inline` are accepted.

| `KSU_HOOK_BACKEND` | Variant | Requirement |
|---|---|---|
| `susfs_inline` | SukiSU, BakaSU, FinaSU | `SUSFS_SUPPORT=true` |
| `tracepoint` | FinaSU; BakaSU | FinaSU allows SUSFS; BakaSU requires `SUSFS_SUPPORT=false` |
| `manual` | BakaSU | `SUSFS_SUPPORT=false` |
| `branch_link` | SukiSU `builtin-new` | `SUSFS_SUPPORT=false` |
| `tamper_syscall_table` | SukiSU `builtin-new` | `SUSFS_SUPPORT=false` |
| `kprobes` | SukiSU `main` | `SUSFS_SUPPORT=false` |

```bash
KSU_VARIANT=finasu KSU_HOOK_BACKEND=tracepoint ./build.sh    # SUSFS + Tracepoint
SUSFS_SUPPORT=false KSU_HOOK_BACKEND=manual KSU_VARIANT=bakasu ./build.sh
SUSFS_SUPPORT=false KSU_HOOK_BACKEND=branch_link ./build.sh
```

### KPM

KPM is SukiSU-only and **off by default**. `KPM_SUPPORT=true` with
`KSU_VARIANT=bakasu` or `KSU_VARIANT=finasu` is rejected: BakaSU/FinaSU and KPM
cannot be enabled together.

```bash
KPM_SUPPORT=true ./build.sh
```

KPM needs more than `CONFIG_KPM=y`:

- `CONFIG_KPM=y` is added and checked after `olddefconfig`.
- `KALLSYMS_ALL` is **enabled by default for every variant** (SukiSU and
  BakaSU): the build writes `CONFIG_KALLSYMS_ALL=y`. `CONFIG_KALLSYMS` itself
  is also kept on because KernelPatch and BakaSU need its symbol table. Set
  `KALLSYMS_ALL=false` for a leaner non-GKI build (`KPM_KALLSYMS_ALL` is the
  legacy alias). If a KPM build does not boot with the default, try
  `KALLSYMS_ALL=false`: KernelPatch then falls back to scanning the image for
  `linux_banner` instead of using the full symbol table.
- SukiSU's KPM loader lives in a KernelPatch-patched kernel image. The build
  downloads `kptools-linux` and `kpimg` from the pinned
  [SukiSU KernelPatch release](https://github.com/SukiSU-Nova/SukiSU_KernelPatch_patch/releases),
  caches them in `.cache/kpm/`, and patches
  `arch/arm64/boot/Image` to `Image.kpm` before packaging.
- The patched image goes into both the AnyKernel3 zip and the fastboot
  `boot.img`. The SukiSU Nova Manager should then report KPM as available;
  its own KPM boot-patch/undo actions can still be used later.
- All downloads use the repository's `.cache/` like the other sources. For an
  offline build, let the tools cache once or point `KPM_KPTOOLS` / `KPM_KPIMG`
  at local files.

KPM is marked experimental upstream and may affect system stability. When
`KPM_SUPERKEY` is empty, the build generates a random key on your machine the
first time and reuses it from `.cache/kpm/superkey`; the key is printed in the
build log. Enter that key in the SukiSU manager when it asks for the KernelPatch
superkey, or set `KPM_SUPERKEY` yourself to use a known value.

By default every component tracks its latest upstream commit: the kernel, SUSFS
(on the kernel-compatible `gki-android13-5.10` branch), SukiSU Nova, AmneziaWG,
Baseband-guard, Droidspaces and AnyKernel3. Set the matching ref variable to a
40-character commit SHA to pin it (branches and tags also work). The cached
checkout is only updated when the resolved commit changes.

`AMNEZIAWG_SUPPORT` builds AmneziaWG in from
[amneziawg-linux-kernel-module](https://github.com/amnezia-vpn/amneziawg-linux-kernel-module);
`AMNEZIAWG_REF` picks its version (empty = latest commit).
`Scripts/add_amneziawg.sh` adds it as `drivers/net/amneziawg` and renames its
`wg_*` symbols to `awg_*`, so it links next to the kernel's own WireGuard.

`DROIDSPACES_SUPPORT` enables Droidspaces on kernels 5.4+:
`Scripts/add_droidspaces.sh` applies the SYSVIPC/POSIX-MQUEUE kABI fixes,
tracking the latest commit of [Droidspaces-OSS](https://github.com/ravindu644/Droidspaces-OSS/blob/main/Documentation/Kernel-Configuration.md)
by default (`DROIDSPACES_REF`; set a commit SHA for a reproducible build),
`Scripts/build_kernel.sh` merges the container config options *last* so they
win over the vendor fragments, and the build fails fast if a required option
does not survive `olddefconfig`. `DROIDSPACES_SYSVIPC_PATCH` selects the
SYSVIPC kABI patch used on kernels below 6.12: if applying it fails or the
phone bootloops after flashing, try another variant from
`.../kernel-patches/GKI/below-kernel-6.12/`. `DROIDSPACES_RESOURCE_LIMITS`
(off by default, kABI-unsafe) adds the `--cpus` / `--pids-limit` cgroup
options: enabling them can make prebuilt vendor modules reject the kernel, so
only turn it on if you need CPU/process limits. Set
`DROIDSPACES_SUPPORT=false` for kernels below 5.4 (the GKI procedure does not
support them).

### Cache and updates

Sources are cached inside this repository in `.cache/` (override with
`SUKIPONG_CACHE`). On every run the script asks each upstream for its current
commit and only fetches when it changed; pinned commits are downloaded once and
never re-fetched. The kernel tree is reset to the cached commit before each
build, while each variant keeps its own build output under `.cache/out/` for
incremental rebuilds. Different `KERNEL_REPO` remotes are cached in separate
`.cache/repos/kernel-<repo>-<hash>/` directories with matching build output, so
switching kernels never reuses another kernel's checkout or objects. The stock
`boot.img` used for the fastboot image is cached under `.cache/stock/` and only
re-downloaded when LineageOS publishes a new build for the device.

Useful checks:

```bash
CHECK_ONLY=true ./build.sh      # show which sources have new commits
OFFLINE=true ./build.sh         # build without any network access
REFRESH=true ./build.sh         # force a source re-check
CLEAN_OUT=true ./build.sh       # rebuild this variant from scratch
CLEAN_CACHE=true ./build.sh     # wipe all cached sources and build output
```

## Credits

- [Pong-Development](https://github.com/Pong-Development/kernel_nothing_sm8475): kernel source
- [MiguVT](https://github.com/MiguVT/NP2_Kernel): original NP² Kernel workflow this project is based on
- [BakaSU maintainers & contributors](https://github.com/Baka-SU/BakaSU)
- [SukiSU Nova maintainers & contributors](https://github.com/SukiSU-Nova/SukiSU-Nova)
- [KernelPatch](https://github.com/bmax121/KernelPatch) and
  [SukiSU's KernelPatch fork](https://github.com/SukiSU-Nova/SukiSU_KernelPatch_patch) (KPM)
- [simonpunk](https://gitlab.com/simonpunk/susfs4ksu) (SUSFS)
- [osm0sis](https://github.com/osm0sis) (AnyKernel3)
- [vc-teahouse & contributors](https://github.com/vc-teahouse/Baseband-guard) (BaseBandGuard)
- [Amnezia](https://github.com/amnezia-vpn/amneziawg-linux-kernel-module) (AmneziaWG)
- [ravindu644](https://github.com/ravindu644/DroidSpaces) & [Droidspaces-OSS](https://github.com/ravindu644/Droidspaces-OSS) (Droidspaces kernel procedure & kABI patches)
