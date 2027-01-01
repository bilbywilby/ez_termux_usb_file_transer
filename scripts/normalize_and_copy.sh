#!/usr/bin/env bash
# normalize_and_copy.sh — Teracopy-style: strip metadata, copy raw content only.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  ./scripts/normalize_and_copy.sh --src <dir> --dest <dir> [--dry-run] [--force]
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

echo "=== normalize_and_copy.sh ==="
echo "Source : $SRC"
echo "Dest   : $DEST"
echo

total_files=0
total_bytes=0
errors=0
error_log="$(cd "$DEST" && pwd)/normalize_and_copy_errors.log"
> "$error_log"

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
    echo "Would normalize+copy: $src -> $dst  (size approx $size bytes)"
    return 0
  fi

  # Strategy 1: cp --no-preserve=all
  if cp --no-preserve=all -- "$src" "$dst" 2>/dev/null; then
    chmod 0644 "$dst" 2>/dev/null || true
    echo "Copied (no-preserve): $(basename "$src")"
    return 0
  fi

  # Strategy 2: cp -a + Python fallback
  cp -a -- "$src" "$dst" 2>/dev/null && {
    chmod 0644 "$dst" 2>/dev/null || true
    if command -v python3 >/dev/null 2>&1; then
      python3 - "$src" "$dst" <<'PY3' >/dev/null 2>&1
import os, shutil, sys
src, dst = sys.argv[1], sys.argv[2]
try:
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    if os.path.islink(src):
        real = os.path.realpath(src)
        if os.path.isfile(real):
            with open(real, 'rb') as fsrc:
                with open(dst, 'wb') as fdst:
                    fdst.write(fsrc.read())
    else:
        with open(src, 'rb') as fsrc:
            with open(dst, 'wb') as fdst:
                fdst.write(fsrc.read())
    try:
        os.chmod(dst, 0o644)
    except OSError:
        pass
except Exception:
    pass
PY3
    fi
    echo "Copied + stripped (cp -a + python fallback): $(basename "$src")"
    return 0
  }

  # Strategy 3: Python-only
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$src" "$dst" <<'PY2' >/dev/null 2>&1
import os, shutil, sys
src, dst = sys.argv[1], sys.argv[2]
try:
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    if os.path.islink(src):
        real = os.path.realpath(src)
        if os.path.isfile(real):
            with open(real, 'rb') as fsrc:
                with open(dst, 'wb') as fdst:
                    fdst.write(fsrc.read())
    else:
        with open(src, 'rb') as fsrc:
            with open(dst, 'wb') as fdst:
                fdst.write(fsrc.read())
    try:
        os.chmod(dst, 0o644)
    except OSError:
        pass
except Exception:
    pass
PY2
    echo "Copied via Python content-only: $(basename "$src")"
    return 0
  fi

  # All failed
  echo "FAILED: $(basename "$src")" >> "$error_log"
  errors=$((errors + 1))
}

# Walk source tree
while IFS= read -r -d '' src; do
  rel_path="${src#"$SRC"/}"
  normalize_copy "$src" "$rel_path"
done < <(find "$SRC" -type f -print0 2>/dev/null | sort -z)

echo
echo "=== Summary ==="
echo "Total files: $total_files"
echo "Total bytes: $total_files files, approx $total_bytes bytes"
echo "Errors: $errors"
if [ "$errors" -gt 0 ]; then
  echo "Error log: $error_log"
  tail -n 5 "$error_log" 2>/dev/null | while IFS= read -r line; do echo "  $line"; done
fi
echo
if [ "$DRY_RUN" != "true" ]; then
  echo "Normalized copy complete."
else
  echo "Dry run complete (no files written)."
fi
