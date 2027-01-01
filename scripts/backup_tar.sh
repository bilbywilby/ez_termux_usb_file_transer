#!/usr/bin/env bash
# backup_tar.sh — create a verified tar.gz backup (optionally split) to a destination.
# Designed for Android/Termux USB backups where exFAT metadata/perms can be unreliable.
set -euo pipefail
umask 077

usage() {
  cat <<'USAGE'
Usage:
  backup_tar.sh --src <dir> --dest <dir> [--name <label>] [--split 4096m] [--gzip-fast]

Examples:
  ./scripts/backup_tar.sh --src "$HOME/projects" --dest /mnt/media_rw/A6A0-C17C
  ./scripts/backup_tar.sh --src "$HOME" --dest /mnt/media_rw/A6A0-C17C --name home --split 4096m --gzip-fast

Notes:
  - Produces .tar.gz (or .tar.gz.part-*) and a .sha256 checksum file.
  - Preserves symlinks/permissions inside the archive (better than exFAT folder copy).
  - Verify: cd <dest> && sha256sum -c <name>.sha256
USAGE
}

SRC=""
DEST=""
NAME=""
SPLIT=""
GZIP_FAST=0

while [ $# -gt 0 ]; do
  case "$1" in
    --src) SRC="${2:-}"; shift 2 ;;
    --dest) DEST="${2:-}"; shift 2 ;;
    --name) NAME="${2:-}"; shift 2 ;;
    --split) SPLIT="${2:-}"; shift 2 ;;
    --gzip-fast) GZIP_FAST=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown arg: $1" >&2; usage; exit 2 ;;
  esac
done

[ -n "$SRC" ] && [ -n "$DEST" ] || { usage; exit 2; }
[ -d "$SRC" ] || { echo "ERROR: source not found: $SRC" >&2; echo "Hint: check the path. Example: --src "$HOME/projects"" >&2; exit 1; }
[ -d "$DEST" ] || { echo "ERROR: dest not found: $DEST" >&2; echo "Hint: run ./scripts/find_usb.sh to find your USB mount (example: /mnt/media_rw/A6A0-C17C)" >&2; exit 1; }
[ -w "$DEST" ] || { echo "ERROR: destination is not writable: $DEST" >&2; echo "Hint: replug USB / unlock phone / check mount permissions." >&2; exit 1; }

base="$(basename "$SRC")"
label="${NAME:-$base}"
stamp="$(date +%Y-%m-%d)"
out="$DEST/${label}-backup-${stamp}.tar.gz"

if [ -e "$out" ] || ls "${out}.part-"* >/dev/null 2>&1; then
  echo "ERROR: output already exists: $out (or parts)" >&2
  exit 1
fi

gzip_cmd=(gzip -1)
[ "$GZIP_FAST" -eq 1 ] && gzip_cmd=(gzip -1)

echo "Source: $SRC"
echo "Dest:   $DEST"
echo "Output: $out"
echo "Split:  ${SPLIT:-none}"
echo

set -o pipefail
if [ -n "$SPLIT" ]; then
  tar -C "$(dirname "$SRC")" -cpf - "$base" | "${gzip_cmd[@]}" | split -b "$SPLIT" - "${out}.part-"
  (cd "$DEST" && sha256sum "$(basename "$out").part-"* > "$(basename "$out").sha256")
  ls -lh "${out}.part-"* "${out}.sha256"
else
  tar -C "$(dirname "$SRC")" -cpf - "$base" | "${gzip_cmd[@]}" > "$out"
  (cd "$DEST" && sha256sum "$(basename "$out")" > "${out}.sha256")
  ls -lh "$out" "${out}.sha256"
fi

echo
echo "Verify:"
echo "  cd '$DEST' && sha256sum -c '$(basename "$out").sha256'"
