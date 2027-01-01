#!/usr/bin/env bash
# finalize_zip.sh – Create a ZIP archive after a successful transfer
# Usage: ./scripts/finalize_zip.sh [--zip] [--zip-name NAME] [--zip-split SIZE] [--zip-pass PASSWORD]
# Requires: 7z (p7zip-full) or zip/unzip

set -euo pipefail

# Defaults
CREATE_ZIP=false
ZIP_NAME="backup_$(date +%Y%m%d_%H%M%S).zip"
ZIP_SPLIT=""
ZIP_PASSWORD=""

# Parse CLI args (only new flags for this step)
while (( $# )); do
    case "$1" in
        --zip)         CREATE_ZIP=true; shift ;;
        --zip-name)    ZIP_NAME="$2"; shift 2 ;;
        --zip-split)   ZIP_SPLIT="$2"; shift 2 ;;
        --zip-pass)    ZIP_PASSWORD="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

# Check if ZIP tools are available
if ! command -v 7z >/dev/null 2>&1 && { command -v zip >/dev/null 2>&1 || command -v unzip >/dev/null 2>&1; }; then
    echo "ZIP tools not available. Install: apt install p7zip-full zip unzip" >&2
    exit 1
fi

# The staged directory is expected at ~/staged_backup or passed via environment
# For this script, we'll use the destination from the manifest or default locations
STAGED_DIR="${STAGED_DIR:-$HOME/staged_backup}"
OUTPUT_DIR="${OUTPUT_DIR:-$HOME}"
ZIP_PATH="${OUTPUT_DIR}/${ZIP_NAME}"

# Refuse if archive already exists
[[ -e "$ZIP_PATH" ]] && { echo "ZIP error: refusing to overwrite existing: $ZIP_PATH" >&2; exit 1; }

# Create temp archive
TMP_ZIP="${OUTPUT_DIR}/.tmp_archive_$$.zip"

if command -v 7z >/dev/null 2>&1; then
    (cd "$STAGED_DIR" && 7z a -tzip -mx=9 "$TMP_ZIP" .) || {
        rm -f "$TMP_ZIP"
        echo "ZIP creation failed" >&2
        exit 1
    }
    7z t "$TMP_ZIP" >/dev/null 2>&1 || {
        rm -f "$TMP_ZIP"
        echo "ZIP test failed" >&2
        exit 1
    }
elif command -v zip >/dev/null 2>&1; then
    (cd "$STAGED_DIR" && zip -r "$TMP_ZIP" .) >/dev/null 2>&1 || {
        rm -f "$TMP_ZIP"
        echo "ZIP creation failed" >&2
        exit 1
    }
    unzip -t "$TMP_ZIP" >/dev/null 2>&1 || {
        rm -f "$TMP_ZIP"
        echo "ZIP test failed" >&2
        exit 1
    }
fi

# Rename temp to final
mv -- "$TMP_ZIP" "$ZIP_PATH" || {
    rm -f "$TMP_ZIP"
    echo "ZIP rename failed" >&2
    exit 1
}

# Record SHA-256 in a sidecar (optional but recommended)
if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$ZIP_PATH" > "${ZIP_PATH}.sha256"
fi

echo "✅ ZIP finalized: $ZIP_PATH"
echo "   SHA-256: $(sha256sum "$ZIP_PATH" | cut -d' ' -f1)"
