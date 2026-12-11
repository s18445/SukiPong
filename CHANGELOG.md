# Changelog

## Unreleased - Local Arch Linux builds

## Changes
- SUSFS patches for Android 17 / kernel 6.18 are adapted to the reworked `show_smaps_rollup()` loop instead of rejecting
- A non-default `KERNEL_REPO` now gets its own `.cache/repos/kernel-<repo>-<hash>/` checkout and matching `.cache/out/<type>-<repo>-<hash>/` build output, instead of sharing (and mixing) the default kernel's cache directories
- Renamed the project to **SukiPong**; zips/boot images are now `SukiPong-<type>.*`, and the cache override is `SUKIPONG_CACHE` (`BAKAPONG_CACHE` is still accepted)
- [SukiSU Nova](https://github.com/SukiSU-Nova/SukiSU-Nova) is now the default root; [BakaSU](https://github.com/Baka-SU/BakaSU) is opt-in with `KSU_VARIANT=bakasu`. BakaSU artifacts get a `-BakaSU` suffix so they never overwrite the default SukiSU release names
- [FinaSU](https://github.com/LyraVoid/FinaSU) built-in support via `KSU_VARIANT=finasu` (`FINASU_REF`, default `dev`): the kernel directory is integrated as `drivers/kernelsu` with `CONFIG_KSU=y`, so it reports as Built-In instead of LKM. FinaSU artifacts get a `-FinaSU` suffix. Built-in requires `KALLSYMS_ALL=true`; KPM is rejected together with FinaSU
- FinaSU trusts the official manager signing certificate by default, so the FinaSU Manager shows **Working** instead of *Not installed* (`FINASU_MANAGER_APK`, `FINASU_MANAGER_SIZE` and `FINASU_MANAGER_HASH` override it for re-signed managers); the cached checkout is unshallowed so the kernel version code matches FinaSU's `30000 + commit count` scheme
- `KPM_SUPERKEY` now defaults to a random key generated on the local machine and cached in `.cache/kpm/superkey`; set `KPM_SUPERKEY` to use a specific key. The key is printed in the build log
- Optional KPM support for SukiSU via `KPM_SUPPORT=true`: builds `CONFIG_KPM`, downloads/caches `kptools-linux` and `kpimg` in `.cache/kpm/`, and patches the kernel `Image` with KernelPatch before packaging. BakaSU + KPM is rejected
- `KPM_KALLSYMS_ALL` (default `false`) leaves `KALLSYMS_ALL` off for GKI builds (removing SukiSU's KPM selects and writing `CONFIG_KALLSYMS_ALL=n`); `true` opts into both `KALLSYMS`/`KALLSYMS_ALL` for non-GKI kernels
- SUSFS automatically retries against the `SUSFS_REPO_FALLBACK` GitHub mirror (default `guruji-byte/susfs4ksu`) when the GitLab repository is unreachable; set it empty to disable
- `CONFIG_LLVM_POLLY` is probed against the actual compiler flags: it is enabled when clang supports Polly and disabled otherwise, so the build never fails on an unknown `-mllvm` option
- Build locally on Arch Linux with `./build.sh`; the GitHub Actions workflows were removed
- All build settings are environment variables (`DROIDSPACES_SUPPORT`, `BBG_SUPPORT`, …); an optional `build.env` is read automatically
- Default kernel source is now [Pong-Development/kernel_nothing_sm8475](https://github.com/Pong-Development/kernel_nothing_sm8475) (default branch `17`)
- Sources are cached in `.cache/` inside the project and only updated when the upstream commit changes; pinned commits are downloaded once
- BakaSU and Baseband-guard are integrated from cached checkouts instead of `curl | bash`; AmneziaWG processing is cached per commit
- `CHECK_ONLY`, `OFFLINE`, `REFRESH`, `CLEAN_OUT`, `CLEAN_CACHE` and `BUILD_ALL` environment switches
- Droidspaces and SUSFS are now enabled by default; Baseband-guard and AmneziaWG stay off
- Every component tracks its latest upstream commit by default (kernel, SUSFS, SukiSU Nova/BakaSU, AmneziaWG, Baseband-guard, Droidspaces, AnyKernel3); set the matching `*_REF` (or `KERNEL_BRANCH` / `SUSFS_REF`) to a commit SHA to pin it
- Every build also writes a fastboot-flashable `dist/SukiPong-<type>-boot.img`, repacked from the latest stock LineageOS `boot.img` (cached once per LineageOS build)

## v1.5.0 - Android 17 (Nov.23 2026)

## Changes
- The zips install on Android 17: AnyKernel3 `supported.versions` is now `13 - 17` (thanks @s18445, #2)
- BakaSU `63ad1ea` (latest `main`, version code 35282)
- SUSFS v2.4.0 (`gki-android13-5.10` at `d480b31`), AmneziaWG v3.1.20261113-02 and Droidspaces-OSS `cdadb9e`: all still the latest

## v1.4.0 - Droidspaces (Nov.20 2026)

## New
- [Droidspaces](https://github.com/ravindu644/DroidSpaces) support (Linux distro containers), using the GKI procedure from [Droidspaces-OSS](https://github.com/ravindu644/Droidspaces-OSS) with its SYSVIPC/POSIX-MQUEUE kABI patches pinned to `cdadb9e` (thanks @s18445, #1)
- Four zips per release: `BakaPong-LineageOS` (base), `-AWG` (AmneziaWG), `-DS` (Droidspaces) and `-AWG-DS` (both). The plain `BakaPong-LineageOS.zip` no longer includes AmneziaWG
- `droidspaces_support` (default off), `droidspaces_sysvipc_patch` and `droidspaces_resource_limits` (default off, kABI-unsafe) workflow inputs

## Changes
- AmneziaWG v3.1.20261113-02 (rejects negative junk tag sizes, bounds aggregate junk spec size)
- BakaSU `7b65bde` (version code 35262), SUSFS v2.4.0
- actions/checkout v7

## v1.3.0 - Latest BakaSU (Nov.11 2026)

## Changes
- BakaSU is no longer pinned: builds use the latest `main` (tested with `548d1dd` and SUSFS v2.4.0). Set `bakasu_ref` to pin a version
- Merged upstream MiguVT/NP2_Kernel (arter97 removal, BakaSU renames)

## v1.2.0 - AmneziaWG (Oct.27 2026)

## New
- [AmneziaWG](https://github.com/amnezia-vpn/amneziawg-linux-kernel-module) built into the kernel (`CONFIG_AMNEZIAWG=y`), next to WireGuard. The AmneziaWG app can then use its kernel backend (*Settings → Use kernel module*, needs root)
- `amneziawg_support` (default on) and `amneziawg_ref` workflow inputs

## v1.1.0 - BakaSU update (Oct.27 2026)

## Changes
- BakaSU bumped to `d5e9e02` (v4.2.0-rc3+), which builds with SUSFS again; fixes the manager asking for a kernel update
- Releases now include the matching BakaSU Manager APK (arm64-v8a)

## Fixed
- `.config` debug artifact was always empty (hidden files are skipped by default)
- Node 20 deprecation warning: `actions/upload-artifact@v7`
- Runner pinned to `ubuntu-24.04` ahead of the `ubuntu-latest` move to 26.04

## v1.0.0 - BakaPong (Oct.18 2026)

## Changes
- Renamed the project to BakaPong; zips are now `BakaPong-<type>.zip`
- Switched root to [BakaSU](https://github.com/Baka-SU/BakaSU) (ReSukiSU was renamed upstream)
- BakaSU defaults to commit `5b76b88`, the last one that builds with SUSFS (BakaSU `main` blocks SUSFS builds for now)
- LineageOS only: dropped the NothingOSS and arter97 builds

## Fixed
- Workflow rejected by GitHub (`uses:` can't take an expression); artifact uploads now use `actions/upload-artifact@v5`
- Builds work on forks: token permissions reduced to `contents: read`
- A bad `bakasu_ref` now fails the build instead of silently using `main`

## New
- `bakasu_ref` input to choose a BakaSU tag or commit (`main` = latest)

## v3.0.5 - The architecture update (Jul.1 2026)

## New
- Better build all system on the workflow
- Improvements on anykernel3 script

## Changes
- Removed KPM Support (Dropped by BakaSU and the patching was tricky)

> Updates not listed here are because there wasn't changes on the workflow, only updated upstream.

## v3.0.4 - The BakaSU Improvement (May.1 2026)

### New
- Fully support KPM
- Made the workflow be able to build any GKI-based kernel, feel free to fork it for your own device/kernel. (Supports custom patches too in case your kernel requires themeeeeee, just put them in the `patches/your_device` folder and pass it to the workflow input)
- Added BaseBandGuard support, allowing to have root while preventing apps and modules touch critical files (Think it like an AppArmor for android).

### Fixed
- Root detection on some banking apps (e.g. Revolut) due to some manual hooks and configs.