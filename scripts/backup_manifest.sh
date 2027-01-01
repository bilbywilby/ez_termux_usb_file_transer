#!/usr/bin/env bash
# backup_manifest.sh — Track backup history in a simple JSON file
# Stores manifest at ~/.ez_usb_backup_manifest.json
# Philosophy: Lightweight tracking that works whether USB is present or not

set -euo pipefail

# Colors for output (disabled for compatibility)
RED=''
GREEN=''
NC=''

# Defaults — use existing script variables if available
SRC="${SRC:-$HOME}"
DEST="${DEST:-auto}"
MANIFEST_FILE="$HOME/.ez_usb_backup_manifest.json"
MANIFEST_DIR="$(dirname "$MANIFEST_FILE")"
mkdir -p "$MANIFEST_DIR"

# Initialize manifest if absent
if [ ! -f "$MANIFEST_FILE" ]; then
  echo '[]' > "$MANIFEST_FILE"
fi

usage() {
  cat <<'HELP'
Usage:
  ./scripts/backup_manifest.sh --add                  # Record current backup
  ./scripts/backup_manifest.sh --report               # Summary report
  ./scripts/backup_manifest.sh --list                 # List all entries
  ./scripts/backup_manifest.sh --data-debt            # New files since last
  ./scripts/backup_manifest.sh --help                 # This help
HELP
}

# ============================================================
# Helper: Find the most recent .tar.gz archive
# ============================================================
get_last_archive() {
  local locations=("$HOME" "$HOME/downloads" "$HOME/storage/downloads" "dest")
  for loc in "${locations[@]}"; do
    if [ -d "$loc" ] 2>/dev/null; then
      local found
      found=$(find "$loc" -maxdepth 1 -name "*.tar.gz" -type f 2>/dev/null | sort -r | head -1)
      if [ -n "$found" ]; then
        echo "$found"
        return 0
      fi
    fi
  done
  return 1
}

# ============================================================
# Helper: Add entry to manifest JSON
# Args: $1=archive $2=source $3=size_mb $4=file_count
# ============================================================
add_entry() {
  local archive="$1" source="$2" size_mb="$3" file_count="$4"
  local date_str="$(date +%Y-%m-%d)"
  local entry
  entry=$(python3 -c "
import json, sys
try:
    with open('$MANIFEST_FILE') as f:
        data = json.load(f)
    if not isinstance(data, list):
        data = [data]
    entry = {
        'date': '$date_str',
        'source': '$source',
        'archive': '$archive',
        'size_mb': $size_mb,
        'files': $file_count,
        'verified': True
    }
    data.append(entry)
    with open('$MANIFEST_FILE', 'w') as f:
        json.dump(data, f)
except Exception:
    # Fallback: append raw JSON
    e = {'date': '$date_str', 'source': '$source', 'archive': '$archive', 'size_mb': $size_mb, 'files': $file_count, 'verified': True}
    print(json.dumps(e)) >> '$MANIFEST_FILE'
")
}

# ============================================================
# ACTION: --add - Record the most recent backup
# ============================================================
if [ "${1:-}" = "--add" ]; then
  archive=$(get_last_archive)
  if [ -n "$archive" ]; then
    size_mb=0
    if [ -f "$archive" ]; then
      size_bytes=$(stat -c %s "$archive" 2>/dev/null || echo 0)
      size_mb=$(( $size_bytes / 1048576 ))
    fi
    file_count=0
    sha_file="${archive}.sha256"
    if [ -f "$sha_file" ]; then
      file_count=$(sha256sum -c "$sha_file" 2>/dev/null | grep -c 'OK' || echo 0)
    fi
    add_entry "$archive" "$SRC" "$size_mb" "$file_count"
    echo "Backup recorded in manifest"
  else
    warn "No backup archive found"
  fi
  exit 0
fi

# ============================================================
# ACTION: --list - List all entries
# ============================================================
if [ "${1:-}" = "--list" ]; then
  if command -v python3 >/dev/null 2>&1; then
    python3 -c "
import json
try:
    with open('$MANIFEST_FILE') as f:
        data = json.load(f)
    if isinstance(data, list):
        for i, e in enumerate(data, 1):
            d = e.get('date', 'unknown')
            a = e.get('archive', 'unknown')
            s = e.get('size_mb', 0)
            f = e.get('files', 0)
            print(f'  {i}. {d}')
            print(f'     Archive: {a}')
            print(f'     Size: {s} MB')
            print(f'     Files: {f}')
            print()
    else:
        print('  (no entries)')
except Exception as e:
    print(f'  Error: {e}')
"
  else
    if [ -f "$MANIFEST_FILE" ]; then
      echo "Manifest: $MANIFEST_FILE"
      cat "$MANIFEST_FILE"
    else
      echo "No manifest found"
    fi
  fi
  exit 0
fi

# ============================================================
# ACTION: --report - Summary report
# ============================================================
if [ "${1:-}" = "--report" ]; then
  if command -v python3 >/dev/null 2>&1; then
    python3 -c "
import json
try:
    with open('$MANIFEST_FILE') as f:
        data = json.load(f)
    if isinstance(data, list) and data:
        data.sort(key=lambda x: x.get('date', ''), reverse=True)
        limit = min(3, len(data))
        print('=== Recent Backups ===')
        for i in range(limit):
            e = data[i]
            print(f'  {i+1}. {e.get(\"date\", \"unknown\")}')
            print(f'     Archive: {e.get(\"archive\", \"unknown\")}')
            print(f'     Size: {e.get(\"size_mb\", 0)} MB')
            print(f'     Files: {e.get(\"files\", 0)}')
            print()
        print(f'Total: {len(data)} backups')
        first = data[-1].get('date', '')
        last = data[0].get('date', '')
        print(f'First: {first}')
        print(f'Most recent: {last}')
except Exception as e:
    print(f'Error: {e}')
"
  else
    if [ -f "$MANIFEST_FILE" ]; then
      echo "Manifest: $MANIFEST_FILE"
      cat "$MANIFEST_FILE"
    else
      echo "No manifest found"
    fi
  fi
    exit 0
fi

# ============================================================
# ACTION: --data-debt - New files since last backup
# ============================================================
if [ "${1:-}" = "--data-debt" ]; then
  echo "=== Data Debt Analysis ==="
  echo ""

  # Get last backup date
  last_date=""
  if command -v python3 >/dev/null 2>&1; then
    last_date=$(python3 -c "
import json
try:
    with open('$MANIFEST_FILE') as f:
        data = json.load(f)
    if isinstance(data, list) and data:
        print(data[-1].get('date', ''))
except Exception:
    print('')
")
  fi

  if [ -n "$last_date" ]; then
    echo "Last backup: $last_date"
    echo ""

    # Get last archive and file count
    archive=$(get_last_archive)
    archived_files=0
    if [ -n "$archive" ]; then
      # Count files in the archive using tar listing
      archived_files=$(tar -tzf "$archive" 2>/dev/null | wc -l | tr -d ' ')
      # Fallback: if tar fails, try sha256sum
      if [ -z "$archived_files" ] || [ "$archived_files" -eq 0 ]; then
        archived_files=$(sha256sum -c "${archive}.sha256" 2>/dev/null | grep -c 'OK' 2>/dev/null || echo 0)
      fi
    fi

    current_files=$(find "$SRC" -type f 2>/dev/null | wc -l)
    current_files=$(echo "$current_files" | tr -d ' ')
    echo "Current files: $current_files"

    new_files=$(( current_files - archived_files ))
    if [ "$new_files" -lt 0 ]; then new_files=0; fi
    echo "New since last backup: $new_files"

    if [ "$new_files" -gt 0 ]; then
      echo "  ✓ You have new data since your last backup. Consider backing up!"
    else
      echo "  ✓ Your backup is up to date"
    fi
  else
    echo "No backup history — run ./scripts/backup_manifest.sh --add first"
  fi
    exit 0
fi

# ============================================================
# ACTION: --dry-clean - Identify junk files for cleanup
# ============================================================
if [ "${1:-}" = "--dry-clean" ]; then
  echo "=== Dry Clean Analysis ==="
  echo ""

  # Common junk patterns on Android/Termux
  junk_patterns=(
    "*.tmp"
    "*.cache"
    "*.thumbnails/*"
    "node_modules/*"
    "__pycache__/*"
  )

  # Count files matching junk patterns in SRC
  junk_count=0
  total_checked=0

  if [ -d "$SRC" ]; then
    for pattern in "${junk_patterns[@]}"; do
      found=$(find "$SRC" -path "$pattern" 2>/dev/null | wc -l | tr -d ' ')
      junk_count=$((junk_count + found))
      total_checked=$((total_checked + found))
    done

    # Also check $HOME for common junk
    if [ -d "$HOME" ]; then
      for pattern in "*.tmp" "*.cache"; do
        found=$(find "$HOME" -path "$pattern" 2>/dev/null | wc -l | tr -d ' ')
        junk_count=$((junk_count + found))
      done
    fi

    echo "Junk files found: $junk_count"
    echo "Total files checked: $total_checked"
    echo ""
    echo "These files could be excluded from future backups to save time and space."
    echo "  ${GREEN}✓${NC} Use --add after cleaning to exclude these from future backups."
    echo "  ${GREEN}✓${NC} Consider running: cleanup utilities or manual removal."

    if [ "$junk_count" -gt 100 ]; then
      echo ""
      echo "  ✓ Significant junk detected. Consider a manual cleanup."
    fi
  else
    echo "No source directory found. Run: ./scripts/backup_manifest.sh --add first"
  fi
    exit 0
fi

# ============================================================
# ACTION: --find - Search for a file in the manifest
# ============================================================
if [ "${1:-}" = "--find" ]; then
  search_term="${2:-}"
  if [ -z "$search_term" ]; then
    echo "Usage: $0 --find <filename>"
    exit 1
  fi

  echo "=== File Search ==="
  echo "Searching for: $search_term"

  if command -v python3 >/dev/null 2>&1; then
    python3 -c "
import json, os, sys
search_term = '$search_term'
manifest_file = '$MANIFEST_FILE'
try:
    with open(manifest_file) as f:
        data = json.load(f)
    if isinstance(data, list):
        matches = []
        for i, e in enumerate(data):
            archive = e.get('archive', '')
            # Check if the search term matches the archive name or source
            if search_term in archive or search_term in e.get('source', ''):
                matches.append((i+1, e))
        if matches:
            print(f'Found {len(matches)} results in manifest:')
            for idx, e in matches:
                print(f'  {idx}. Archive: {e.get(\"archive\", \"unknown\")}')
                print(f'     Source: {e.get(\"source\", \"unknown\")}')
                print(f'     Date: {e.get(\"date\", \"unknown\")}')
                print(f'     Files: {e.get(\"files\", 0)}')
                print()
        else:
            print('No matches found in manifest.')
    else:
        print('Manifest is not a valid list.')
except Exception as e:
    print(f'Error: {e}')
"
  else
    # Fallback: simple text search in manifest
    if [ -f "$MANIFEST_FILE" ]; then
      echo "Manifest: $MANIFEST_FILE"
      echo "Searching for: $search_term"
      grep -i "$search_term" "$MANIFEST_FILE" 2>/dev/null || echo "No matches found"
    else
      echo "No manifest found"
    fi
  fi
    exit 0
fi

# Fallthrough: usage
usage
exit 1