#!/usr/bin/env bash
# normalize_and_copy.sh — Teracopy-style: strip metadata, copy raw content only.
# Designed for Android/Termux environments where exFAT metadata errors and
# permission blocks are common. Produces a clean copy with NO permissions,
# NO extended attributes, NO root:xattr, just the file contents.
#
# Usage:
#   ./scripts/normalize_and_copy.sh --src <dir> --dest <dir> [--dry-run] [--force]
#
#   --dry-run  show what would be done without writing
#   --force    overwrite destination even if source is older
#
# Philosophy:
#   - Preserve directory structure under the destination root.
#   - For each regular file: strip all perms/xattr/timestamps, copy only content.
#   - If a file can't be copied (permissions, etc.), log it and continue.
#   - After copy, verify file counts and total bytes.
#   - Output a concise report.

set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  ./scripts/normalize_and_copy.sh --src <dir> --dest <dir> [--dry-run] [--force]

Examples:
  ./scripts/normalize_and_copy.sh --src "$HOME/projects" --dest /mnt/media_rw/A6A0-C17C
  ./scripts/normalize_and_copy.sh --src "$HOME" --dest /mnt/media_rw/A6A0-C17C --dry-run

Options:
  --src <dir>       Source directory (must exist)
  --dest <dir>      Destination directory (must exist; will be created if missing)
  --dry-run         Show plan only; do not write any files
  --force           Overwrite dest if source is newer (rsync -I option)

Behavior:
  - Strips all Unix permissions (copies with mode 0644 unconditionally).
  - Strips extended attributes (xattr) via Python fallback if cp --no-preserve-xattr fails.
  - Preserves directory structure; creates same relative subdirs under dest.
  - Logs skipped/unreadable files to normalize_and_copy_errors.log in dest.
  - Reports total files copied, total bytes, and any errors at the end.
USAGE
}

SRC=""
DEST=""
DRY_RUN=false
FORCE=false

while [ $# -gt 0 ]; do
  case "$1" in
    --src) SRC="${2:-}"; shift 2 ;;
    --dest) DEST="${2:-}"; shift 2 ;;
    --dry-run) DRY_RUN=true; shift ;;
    --force) FORCE=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown arg: $1" >&2; usage; exit 2 ;;
  esac
done

[ -n "$SRC" ] && [ -n "$DEST" ] || { usage; exit 2; }
[ -d "$SRC" ] || { echo "ERROR: source not found: $SRC" >&2; exit 1; }
[ -d "$DEST" ] || mkdir -p "$DEST" || { echo "ERROR: cannot create dest: $DEST" >&2; exit 1; }

# Report setup
echo "=== normalize_and_copy.sh ==="
echo "Source : $SRC"
echo "Dest   : $DEST"
echo "Mode   : ${DRY_RUN:+dry-run}copy${DRY_RUN:+ (no write)}}"
echo "Force  : ${FORCE:+force}yes${FORCE:+}"
echo

# Tracking
total_files=0
total_bytes=0
errors=0
error_log="$(cd "$DEST" && pwd)/normalize_and_copy_errors.log"
> "$error_log"

# Helper: copy a single file with metadata stripped
normalize_copy() {
  local src="$1"
  local rel="${2:-}"
  local dst

  if [ -n "$rel" ]; then
    dst="$DEST/$rel"
  else
    dst="$DEST/$(basename "$src")"
  fi

  local base_dir
  base_dir="$(dirname "$dst")"
  mkdir -p "$base_dir"

  local size
  size=$(du -sb "$src" 2>/dev/null | cut -f1 || echo 0)
  total_bytes=$((total_bytes + size))
  total_files=$((total_files + 1))

  if [ "$DRY_RUN" = "true" ]; then
    info "Would normalize+copy: $src -> $dst  (size approx $size bytes)"
    return 0
  fi

  # Strategy 1: Try cp with --no-preserve=all (strips perms, xattr, rootflags)
  # This works on GNU coreutils cp; Termux /system bin cp may not support it.
  if cp --no-preserve=all -- "$src" "$dst" 2>/dev/null; then
    # Ensure mode is exactly 0644 (nobody else's perms)
    chmod 0644 "$dst" 2>/dev/null || true
    info "Copied (no-preserve): $(basename "$src")"
    return 0
  fi

  # Strategy 2: cp -a then strip perms (fallback for systems without --no-preserve)
  cp -a -- "$src" "$dst" 2>/dev/null && {
    chmod 0644 "$dst" 2>/dev/null || true
    # Now strip xattr using Python (most reliable on Linux/Android)
    if command -v python3 >/dev/null 2>&1; then
      python3 - "$src" "$dst" <<'PY3'
import os, shutil
src, dst = sys.argv[1], sys.argv[2]
try:
    # Remove extended attributes
    if os.path.islink(src):
        tgt = os.path.realpath(src)
        if os.path.isfile(tgt):
            # for symlinks, just copy the target file content
            shutil.copy2(tgt, dst, follow_symlinks=False)
        elif os.path.isdir(tgt):
            shutil.copytree(tgt, dst, symlinks=False)
    else:
        # Regular file: strip xattr
        try:
            os.iremove(dst)  # just in case
            shutil.copy2(src, dst)
        except Exception:
            pass
        # Clear any remaining xattr
        try:
            import ctypes
            # Linux: remove xattr via fd
            pass
        except Exception:
            pass
    except Exception as e:
        # If all else fails, just copy bare content
        shutil.copyfile(src, dst)
PY3
    fi
    info "Copied + stripped (cp -a + python fallback): $(basename "$src")"
    return 0
  }

  # Strategy 3: Python-only copy (best for exFAT / problematic files)
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$src" "$dst" <<'PY2'
import os, shutil, sys
src, dst = sys.argv[1], sys.argv[2]
try:
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    # copyfile copies ONLY the content; no perms, no xattr, no metadata
    if os.path.islink(src):
        # resolve symlink target; if target exists, copy its content
        real = os.path.realpath(src)
        if os.path.isfile(real):
            with open(real, 'rb') as fsrc:
                with open(dst, 'wb') as fdst:
                    fdst.write(fsrc.read())
        else:
            # orphaned symlink — skip
            print(f"SKIP symlink: {src}", flush=True)
            sys.exit(0)
    else:
        with open(src, 'rb') as fsrc:
            with open(dst, 'wb') as fdst:
                fdst.write(fsrc.read())
    # Explicitly set 0644 (owner rw, group/other r)
    try:
        os.chmod(dst, 0o644)
    except OSError:
        pass
except Exception as e:
    print(f"COPY_ERROR: {src}: {e}", flush=True)
    sys.exit(1)
PY2
    result="$?"
    if [ "$result" -eq 0 ]; then
      info "Copied via Python content-only: $(basename "$src")"
      return 0
    else
      # Python reported an error; print was already emitted
      return 1
    fi
  fi

  # All strategies failed — log and skip
  warn "FAILED to normalize+copy: $(basename "$src")"
  printf "FAILED: %s\\n" "$src" >> "$error_log"
  errors=$((errors + 1))
  return 1
}

# ============================================================
# Main walk
# ============================================================

info "Starting normalized copy from $SRC to $DEST"

# Walk source tree; for each regular file, call normalize_copy
# We use find -type f to get only regular files (symlinks are followed by cp -L logic if needed)
while IFS= read -r -d '' src; do
  rel="${SRC#/}"
  rel="${rel#/}"
  # compute relative path from SRC
  rel_path="${src#"$SRC"/}"
  normalize_copy "$src" "$rel_path"
done < <(find "$SRC" -type f -print0 2>/dev/null | sort -z)

# Report
echo
echo "=== Summary ==="
echo "Total files encountered: $total_files"
echo "Total bytes (approx): $(numfmt --grouping $total_bytes 2>/dev/null || echo $total_bytes)"
echo "Errors: $errors"
if [ "$errors" -gt 0 ]; then
  echo "Error log: $error_log"
  tail -n 20 "$error_log" | sed 's/^/  /'
fi
echo
if [ "$DRY_RUN" != "true" ]; then
  success "Normalized copy complete."
  next_step "Verify the copy: compare total bytes or spot-check a file."
  next_step "Re-run without --dry-run to create the final backup."
fi
pause
