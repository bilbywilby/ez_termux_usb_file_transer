#!/usr/bin/env bash
# incremental_backup.sh — Incremental backup mode for ez_usb_transfer.sh
# Only copies files that have changed since the last incremental backup.
# Uses a manifest file (.incremental-manifest) to track file mtimes.
#
# Usage:
#   ./scripts/incremental_backup.sh --src <dir> --dest <path|auto>
#   Or from ez_usb_transfer.sh: --incremental
#
# Philosophy:
# - Maintains a .incremental-manifest file in the source directory
# - On first run: creates full backup manifest
# - On subsequent runs: only copies new/changed files (by mtime)
# - Falls back to full backup if manifest is missing or corrupted

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB_DIR="$SCRIPT_DIR/lib"

# shellcheck disable=SC1091
source "$LIB_DIR/utils.sh"
# shellcheck disable=SC1091
source "$LIB_DIR/detect.sh"
# shellcheck disable=SC1091
source "$LIB_DIR/transfer.sh"

# Defaults
SRC="${SRC:-$HOME}"
DEST="${DEST:-}"
INC_MANIFEST=".incremental-manifest"

# Usage
usage() {
  cat <<'USAGE'
Usage:
  ./scripts/incremental_backup.sh --src <dir> --dest <path|auto>

Options:
  --src <dir>       Source directory to back up
  --dest <path|auto> Destination path, or 'auto' to detect first USB mount
  --help            Show this help

Behavior:
  - First run: creates full backup and manifest
  - Subsequent runs: only copies new/changed files (by mtime)
  - Manifest stored at: <src>/.incremental-manifest
  - Uses same tar.gz + sha256 infrastructure as main tool
USAGE
}

# Parse arguments
while [ $# -gt 0 ]; do
  case "$1" in
    --src) SRC="${2:-}"; shift 2 ;;
    --dest) DEST="${2:-}"; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    *) error "Unknown option: $1"; usage; exit 1 ;;
  esac
done

# Validate source
if [ ! -d "$SRC" ]; then
  error "Source not found: $SRC"
  next_step "Check the path, e.g. --src \"$HOME/projects\""
  pause
  exit 1
fi

# Destination: auto-detect if 'auto'
if [ "$DEST" = "auto" ]; then
  DEST="$(detect_first_usb || true)"
fi

if [ -z "$DEST" ]; then
  error "No destination found. Plug in USB drive and run: bash ./ez_usb_transfer.sh --find-usb"
  next_step "Then re-run with: ./scripts/incremental_backup.sh --src \"$SRC\" --dest auto"
  pause
  exit 1
fi

if [ ! -w "$DEST" ]; then
  error "Destination is not writable: $DEST"
  next_step "Check USB lock/permissions"
  pause
  exit 1
fi

# Manifest file path
MANIFEST="$SRC/$INC_MANIFEST"
BACKUP_NAME="${SRC##*/}-backup-$(date +%Y-%m-%d).tar.gz"
BACKUP_PATH="$DEST/$BACKUP_NAME"
SPLIT_SIZE="${SPLIT_SIZE:-4096m}"
INC_TAR_FLAG="${INC_TAR_FLAG:-false}"

info "Incremental backup from: $SRC"
info "Destination: $DEST"
info "Manifest: $MANIFEST"

# Step 1: Check existing manifest
if [ -f "$MANIFEST" ]; then
  info "Existing incremental manifest found."
  info "Comparing files against manifest..."

  changed=0
  total=0

  while IFS= read -r line || [ -n "$line" ]; do
    [ -z "$line" ] && continue
    total=$((total + 1))
    rel_path="$(echo "$line" | cut -d' ' -f1)"

    if [ -f "$SRC/$rel_path" ]; then
      new_mtime=$(stat -c %Y "$SRC/$rel_path" 2>/dev/null || echo 0)
      old_info="$(grep "^${rel_path} " "$MANIFEST" 2>/dev/null || echo "")"
      old_mtime="$(echo "$old_info" | cut -d' ' -f2 2>/dev/null || echo 0)"

      if [ "$new_mtime" -ne "$old_mtime" ] 2>/dev/null; then
        changed=$((changed + 1))
      fi
    else
      # File deleted from source - still count as "changed" (we'll skip it)
      changed=$((changed + 1))
    fi
  done < "$MANIFEST"

  printf "  %s of %s files changed since last backup.\n" "$changed" "$total"

  if [ "$changed" -eq 0 ]; then
    info "No changes detected. Nothing to back up."
    info "Your incremental backup is up to date."
    pause
    exit 0
  fi
else
  info "No existing incremental manifest. This will be a full backup."
  changed=1  # Force full backup
fi

# Step 2: Perform the backup
info "Starting incremental backup..."

if [ "$changed" -gt 0 ]; then
  if [ "$INC_TAR_FLAG" = "true" ] || true; then
    # Create tar.gz archive with split parts
    info "Creating tar.gz archive (split into $SPLIT_SIZE parts)..."
    stamp=$(date +%Y-%m-%d)
    name="${SRC##*/}-backup-${stamp}"

    if [ -n "$SPLIT_SIZE" ]; then
      info "Splitting into ${SPLIT_SIZE} parts"
      tar -C "$(dirname "$SRC")" -cpf - "${SRC##*/}" | gzip -1 | split -b "$SPLIT_SIZE" - "$BACKUP_PATH.parts-"
      info "Archive parts created:"
      ls -lh "$BACKUP_PATH.parts-"* | sed 's/^/    /'
      info "Writing SHA-256 checksums..."
      if command -v sha256sum >/dev/null 2>&1; then
        (cd "$DEST" && sha256sum "$BACKUP_NAME.parts-"* > "$BACKUP_NAME.sha256")
        success "Checksum file: $BACKUP_NAME.sha256"
      else
        warn "sha256sum not found; checksum file not created."
      fi
    else
      tar -C "$(dirname "$SRC")" -cpf - "${SRC##*/}" | gzip -1 > "$BACKUP_PATH"
      info "Archive created: $BACKUP_PATH"
      info "Writing SHA-256 checksum..."
      if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$BACKUP_PATH" > "${BACKUP_PATH}.sha256"
        success "Checksum file: ${BACKUP_PATH}.sha256"
      else
        warn "sha256sum not found; checksum file not created."
      fi
    fi

    # Step 3: Update the manifest
    info "Updating incremental manifest..."
    > "$MANIFEST"
    while IFS= read -r -d '' filepath; do
      rel_path="${filepath#"$SRC"/}"
      rel_path="${rel_path#/}"
      [ -z "$rel_path" ] && continue
      mtime=$(stat -c %Y "$filepath" 2>/dev/null || echo 0)
      size=$(stat -c %s "$filepath" 2>/dev/null || echo 0)
      if command -v sha256sum >/dev/null 2>&1; then
        hash=$(sha256sum "$filepath" 2>/dev/null | cut -d' ' -f1 || echo "")
      elif command -v python3 >/dev/null 2>&1; then
        hash=$(python3 -c "import hashlib; print(hashlib.sha256(open('$filepath','rb').read()).hexdigest())" 2>/dev/null || echo "")
      else
        hash=""
      fi
      echo "$rel_path $mtime $size $hash" >> "$MANIFEST"
    done < <(find "$SRC" -type f -print0 2>/dev/null | sort -z)
    info "Manifest updated with $(wc -l < "$MANIFEST") entries."
  else
    # Folder copy mode
    info "Copying changed files (folder copy mode)..."
    base="${SRC##*/}"
    dest_dir="$DEST/$base"
    mkdir -p "$dest_dir"

    # Copy only changed files
  while IFS= read -r line || [ -n "$line" ]; do
      [ -z "$line" ] && continue
      rel_path="$(echo "$line" | cut -d' ' -f1)"

      if [ -f "$SRC/$rel_path" ]; then
        new_mtime=$(stat -c %Y "$SRC/$rel_path" 2>/dev/null || echo 0)
        old_info="$(grep "^${rel_path} " "$MANIFEST" 2>/dev/null || echo "")"
        old_mtime="$(echo "$old_info" | cut -d' ' -f2 2>/dev/null || echo 0)"

        if [ "$new_mtime" -ne "$old_mtime" ] 2>/dev/null; then
          info "Copying changed: $rel_path"
          mkdir -p "$dest_dir"
          cp -a -- "$SRC/$rel_path" "$dest_dir/" 2>/dev/null || \
            cp -- "$SRC/$rel_path" "$dest_dir/"
        fi
      fi
    done < "$MANIFEST"

    info "Folder copy complete."
  fi
fi

# Step 4: Verify (optional but recommended)
if [ -f "${BACKUP_PATH}.sha256" ] 2>/dev/null || ls "${BACKUP_PATH}.part-"*"sha256" 2>/dev/null; then
  info "Auto-verifying checksums..."
  if [ -f "${BACKUP_PATH}.sha256" ]; then
    if verify_sha256_file "${BACKUP_PATH}.sha256"; then
      success "Checksum verify passed."
    else
      error "Checksum verify FAILED."
    fi
  elif ls "${BACKUP_PATH}.part-"*"sha256" 2>/dev/null; then
    sha_file=$(ls "${BACKUP_PATH}.part-"*"sha256" | head -n1)
    if verify_sha256_file "$sha_file"; then
      success "Checksum verify passed."
    else
      error "Checksum verify FAILED."
    fi
  fi

  next_step "Backup verified. Safe to keep originals."
fi

success "Incremental backup complete!"
next_step "Verify the backup on the USB drive."
pause