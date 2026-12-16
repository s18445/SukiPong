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
backup_dir=$(mktemp -d)
trap 'rm -rf "$fixed_patch" "$backup_dir"' EXIT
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

# Linux 6.18 reworked the show_smaps_rollup() VMA loop. The
# gki-android17-6.18 patch still carries hunks against the old loop, which
# reject rather than apply. When the new layout is present, drop those two
# hunks here and insert the equivalent SUS_MAP skip after patching.
python3 - "$fixed_patch" "$KERNEL_DIR/fs/proc/task_mmu.c" <<'PY'
import sys

patch_path, target_path = sys.argv[1:3]
old_loop = (
    "\t\t\t/* Case 3 above */\n"
    "\t\t\tif (!vma)\n"
    "\t\t\t\tbreak;\n"
    "\n"
    "\t\t\t/* Case 1 and 2 above */\n"
    "\t\t\tif (vma->vm_start >= last_vma_end) {\n"
)
with open(target_path, encoding="utf-8", errors="surrogateescape") as fh:
    if old_loop not in fh.read():
        sys.exit(0)

with open(patch_path, encoding="utf-8", errors="surrogateescape") as fh:
    lines = fh.readlines()

out = []
dropped = 0
i = 0
while i < len(lines):
    if lines[i].startswith("@@ ") and "show_smaps_rollup" in lines[i]:
        i += 1
        while i < len(lines) \
              and not lines[i].startswith("@@ ") \
              and not lines[i].startswith("diff --git "):
            i += 1
        dropped += 1
        continue
    out.append(lines[i])
    i += 1

if dropped not in (0, 2):
    sys.exit(
        "add_susfs.sh: expected 0 or 2 pre-6.18 show_smaps_rollup hunks, dropped %d"
        % dropped
    )

with open(patch_path, "w", encoding="utf-8", errors="surrogateescape") as fh:
    fh.writelines(out)
if dropped:
    sys.stderr.write(
        "add_susfs.sh: replaced pre-6.18 show_smaps_rollup hunks with a 6.18-compatible skip\n"
    )
PY

mapfile -t patched_files < <(sed -n 's#^+++ b/##p' "$fixed_patch" | sort -u)
for rel in "${patched_files[@]}"; do
  [ -f "$KERNEL_DIR/$rel" ] || continue
  mkdir -p "$backup_dir/$(dirname "$rel")"
  cp -a "$KERNEL_DIR/$rel" "$backup_dir/$rel"
done
restore_patched_files() {
  local rel
  for rel in "${patched_files[@]}"; do
    if [ -f "$backup_dir/$rel" ]; then
      cp -a "$backup_dir/$rel" "$KERNEL_DIR/$rel"
    fi
    rm -f "$KERNEL_DIR/$rel.rej" "$KERNEL_DIR/$rel.orig"
  done
}

patch_args=(-p1 --batch)
if is_true "${SUSFS_FORCE:-false}"; then
  patch_args+=(--force)
fi

if ! patch "${patch_args[@]}" < "$fixed_patch"; then
  # Fallback for kernels whose fs/exec.c carries BakaSU's
  # CONFIG_KSU_MANUAL_HOOK hooks inside do_execveat_common(). The SUSFS hunk
  # expects only the plain function body, so its context rejects there. Undo
  # the partial normal attempt, then insert the existing manual-hook block into
  # a copy of the hunk as unchanged context and retry. The block is preserved
  # in the patched result and SUSFS applies alongside it.
  warn "SUSFS patch did not apply cleanly; restoring files and retrying with fs/exec.c manual-hook compatibility fix"
  restore_patched_files
  python3 - "$fixed_patch" "$KERNEL_DIR/fs/exec.c" <<'PY'
import re
import sys

patch_path, target_path = sys.argv[1:3]

manual_block = (
    "#ifdef CONFIG_KSU_MANUAL_HOOK\n"
    "\tksu_handle_execveat(&fd, &filename, &argv, &envp, &flags);\n"
    "#endif\n"
    "\n"
)

with open(target_path, encoding="utf-8", errors="surrogateescape") as fh:
    target = fh.read()

func_marker = "static int do_execveat_common(int fd, struct filename *filename,"
func_idx = target.find(func_marker)
if func_idx < 0:
    sys.exit(0)
if manual_block not in target[func_idx:func_idx + 1500]:
    sys.exit(0)

with open(patch_path, encoding="utf-8", errors="surrogateescape") as fh:
    lines = fh.readlines()

in_exec = False
hunk_start = hunk_end = None
for i, line in enumerate(lines):
    if line.startswith("diff --git "):
        in_exec = line.startswith("diff --git a/fs/exec.c ")
    elif in_exec and line.startswith("@@ "):
        j = i + 1
        while j < len(lines) and not lines[j].startswith(("@@ ", "diff --git ")):
            j += 1
        body = lines[i + 1:j]
        if any(l.startswith("+\tbool is_su_session = false;") for l in body):
            hunk_start, hunk_end = i, j
            break

if hunk_start is None:
    sys.exit(0)

body = lines[hunk_start + 1:hunk_end]
if any(l == " #ifdef CONFIG_KSU_MANUAL_HOOK\n" for l in body):
    sys.exit(0)
insert_at = next(
    (k for k, l in enumerate(body) if l == " \tif (IS_ERR(filename))\n"),
    None,
)
if insert_at is None:
    sys.exit(0)

body[insert_at:insert_at] = [" " + l for l in manual_block.splitlines(keepends=True)]

match = re.match(r"@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)", lines[hunk_start])
old_start, new_start = int(match.group(1)), int(match.group(3))
tail = lines[hunk_start][match.end():]
old_count = sum(1 for l in body if l.startswith((" ", "-")))
new_count = sum(1 for l in body if l.startswith((" ", "+")))
lines[hunk_start] = "@@ -%d,%d +%d,%d @@%s" % (
    old_start, old_count, new_start, new_count, tail,
)
lines[hunk_start + 1:hunk_end] = body

with open(patch_path, "w", encoding="utf-8", errors="surrogateescape") as fh:
    fh.writelines(lines)
sys.stderr.write(
    "add_susfs.sh: adapted fs/exec.c do_execveat_common hunk for "
    "CONFIG_KSU_MANUAL_HOOK layout\n"
)
PY
  if ! patch "${patch_args[@]}" < "$fixed_patch"; then
    if is_true "${SUSFS_FORCE:-false}"; then
      warn "SUSFS patch failed even with the fs/exec.c manual-hook compatibility fix; continuing because SUSFS_FORCE=true"
    else
      die "SUSFS patch failed even with the fs/exec.c manual-hook compatibility fix"
    fi
  fi
fi

# Add the SUS_MAP skip for the reworked loop: advance past a sus_map VMA
# without gathering its stats, matching what the dropped hunks did.
python3 - "$KERNEL_DIR/fs/proc/task_mmu.c" <<'PY'
import sys

path = sys.argv[1]
old_loop = (
    "\t\t\t/* Case 3 above */\n"
    "\t\t\tif (!vma)\n"
    "\t\t\t\tbreak;\n"
    "\n"
    "\t\t\t/* Case 1 and 2 above */\n"
    "\t\t\tif (vma->vm_start >= last_vma_end) {\n"
)
new_loop = (
    "\t\t\t/* Case 3 above */\n"
    "\t\t\tif (!vma)\n"
    "\t\t\t\tbreak;\n"
    "\n"
    "#ifdef CONFIG_KSU_SUSFS_SUS_MAP\n"
    "\t\t\tif (vma->vm_file &&\n"
    "\t\t\t    SUSFS_IS_INODE_SUS_MAP(file_inode(vma->vm_file))) {\n"
    "\t\t\t\tlast_vma_end = vma->vm_end;\n"
    "\t\t\t\tcontinue;\n"
    "\t\t\t}\n"
    "#endif // #ifdef CONFIG_KSU_SUSFS_SUS_MAP\n"
    "\n"
    "\t\t\t/* Case 1 and 2 above */\n"
    "\t\t\tif (vma->vm_start >= last_vma_end) {\n"
)
with open(path, encoding="utf-8", errors="surrogateescape") as fh:
    text = fh.read()
func_start = text.find("static int show_smaps_rollup")
if func_start < 0:
    sys.exit(0)
func_end = text.find("\nstatic ", func_start + 1)
func = text[func_start:] if func_end < 0 else text[func_start:func_end]
if "SUSFS_IS_INODE_SUS_MAP" in func or old_loop not in text:
    sys.exit(0)
with open(path, "w", encoding="utf-8", errors="surrogateescape") as fh:
    fh.write(text.replace(old_loop, new_loop, 1))
sys.stderr.write("add_susfs.sh: added 6.18 SUS_MAP skip to show_smaps_rollup()\n")
PY

log "SUSFS $SUSFS_BRANCH applied"
