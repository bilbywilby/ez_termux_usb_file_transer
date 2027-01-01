#!/usr/bin/env bash
# lib/archive.sh
# ----------------------------------------------------------------------
# High-Compression Archiving Stage (WinRAR-style using 7z)
# ----------------------------------------------------------------------
set -euo pipefail

# ----------------------------------------------------------------------
# archive_destination()
#   $1  dest_dir (The folder on USB containing the transferred files)
#   $2  archive_name (Name of the final zip/7z file)
#   $3  split_size (e.g., "4g", "100m" - Optional)
#   $4  password (Optional)
# ----------------------------------------------------------------------
archive_destination() {
    local dest_dir="$1"
    local archive_name="$2"
    local split_size="${3:-}"
    local password="${4:-}"
    local final_archive="${dest_dir}/${archive_name}.7z"
    local tmp_archive="${final_archive}.tmp"

    echo "📦 Entering Final Archiving Stage..."

    # Check if 7z is installed
    if ! command -v 7z &> /dev/null; then
        echo "❌ Error: p7zip (7z) is not installed. Run: pkg install p7zip" >&2
        return 1
    fi

    # Build 7z command
    # -t7z: 7zip format
    # -mx=9: Ultra compression (WinRAR 'Best' equivalent)
    # -m0=lzma2: Modern high-compression algorithm
    local cmd=("7z" "a" "-t7z" "-mx=9" "-m0=lzma2")

    # Add split size if provided (WinRAR Spanned Archive style)
    if [[ -n "$split_size" ]]; then
        cmd+=("-v${split_size}")
    fi

    # Add password and encrypt headers if provided
    if [[ -n "$password" ]]; then
        cmd+=("-p${password}" "-mhe=on")
    fi

    # Set the output (Atomic .tmp)
    cmd+=("${tmp_archive}")

    # Target the files in the destination directory
    # We use the destination directory as the root to avoid storing full paths
    cmd+=("-root=${dest_dir}" "${dest_dir}/*")

    echo "🚀 Compressing files using Ultra-LZMA2..."
    if "${cmd[@]}" ; then
        # Atomic commit of the archive
        mv -f "${tmp_archive}" "${final_archive}"
        echo "✅ Archive created successfully: ${final_archive}"
        return 0
    else
        echo "❌ Archiving failed!"
        rm -f "${tmp_archive}"
        return 1
    fi
}
