#!/usr/bin/env bash
# Apply SUSFS from the local cache.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/cache.sh"

: "${KERNEL_DIR:?}" "${SUSFS_DIR:?}" "${SUSFS_BRANCH:?}" "${SUSFS_SHA:?}"

actual=$(git -C "$SUSFS_DIR" rev-parse HEAD 2>/dev/null || true)
if [ "$actual" != "$SUSFS_SHA" ]; then
  die "SUSFS checkout is ${actual:-unknown}, expected $SUSFS_SHA"
fi

cd "$KERNEL_DIR"

[ -d "$SUSFS_DIR/kernel_patches" ] || die "SUSFS patches not found in $SUSFS_DIR"

cp "$SUSFS_DIR"/kernel_patches/fs/* ./fs/
cp "$SUSFS_DIR"/kernel_patches/include/linux/* ./include/linux/

susfs_patch="$SUSFS_DIR/kernel_patches/50_add_susfs_in_${SUSFS_BRANCH}.patch"
[ -f "$susfs_patch" ] || die "SUSFS patch not found: $susfs_patch"

# The gki-android13-5.10 patch's fs/stat.c vfs_statx hunk predates a kernel
# change that inserts an error check between vfs_getattr() and the mnt_id
# assignment:
#	error = vfs_getattr(&path, stat, request_mask, flags);
#	if (error)
#		goto out_path;
#	stat->mnt_id = ...
# Without those two context lines the hunk rejects (interior context
# mismatch, not fuzz), and patch aborts the build when SUSFS_FORCE=false.
# Fix up a copy of the patch -- never the cached checkout, which sync_repo
# resets to the upstream commit -- adding the context lines and adjusting
# the hunk counts (12/37 -> 14/39). If upstream already ships the fixed
# hunk, the copy is left unchanged.
fixed_patch=$(mktemp)
trap 'rm -f "$fixed_patch"' EXIT
python3 - "$susfs_patch" "$fixed_patch" <<'PY'
import sys

src, dst = sys.argv[1:3]
with open(src, encoding="utf-8", errors="surrogateescape") as fh:
    lines = fh.read().splitlines(keepends=True)

pristine = "@@ -190,12 +254,37 @@ static int vfs_statx(int dfd, const char __user *filename, int flags,"
fixed = "@@ -190,14 +254,39 @@ static int vfs_statx(int dfd, const char __user *filename, int flags,"
getattr_ctx = " \terror = vfs_getattr(&path, stat, request_mask, flags);\n"
err_ctx = (" \tif (error)\n", " \t\tgoto out_path;\n")

out = list(lines)
header_idx = next(
    (i for i, line in enumerate(lines) if line.startswith(pristine)), None
)
applied = False
if header_idx is not None:
    # Stay inside this hunk: stop at the next hunk or file header.
    end = header_idx + 1
    while end < len(lines) and not lines[end].startswith(("@@ ", "diff --git")):
        end += 1
    for j in range(header_idx + 1, end):
        if lines[j] == getattr_ctx:
            out[header_idx] = lines[header_idx].replace(pristine, fixed, 1)
            out[j + 1:j + 1] = err_ctx
            applied = True
            sys.stderr.write(
                "add_susfs.sh: fixed fs/stat.c vfs_statx hunk context "
                "for kernels with a vfs_getattr error check\n"
            )
            break

if not applied:
    # Pristine hunk not found in that form: either upstream already fixed
    # it or the layout changed. Apply the patch as-is and let patch judge.
    sys.stderr.write(
        "add_susfs.sh: fs/stat.c vfs_statx hunk not in pristine form; "
        "applying SUSFS patch unchanged\n"
    )

with open(dst, "w", encoding="utf-8", errors="surrogateescape") as fh:
    fh.writelines(out)
PY

if is_true "${SUSFS_FORCE:-false}"; then
  patch -p1 --force < "$fixed_patch" || echo "Continuing despite patch failure"
else
  patch -p1 < "$fixed_patch"
fi

log "SUSFS $SUSFS_BRANCH applied"
