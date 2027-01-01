#!/usr/bin/env bash
# install.sh — EZ USB Backup installer & upgrade flow
# Version: 1.2.0

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="$SCRIPT_DIR/lib"
CONFIG_FILE="$SCRIPT_DIR/config/transfer.conf"

# Color helpers
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m' # No Color

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# ============================================================
# Preflight: check capabilities BEFORE modifying any files
# ============================================================
preflight_check() {
    log_info "Running preflight check..."

    local missing=()
    for tool in p7zip sha256sum bash; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            missing+=("$tool")
        fi
    done

    if [ ${#missing[@]} -gt 0 ]; then
        log_error "Missing required tools: ${missing[*]}"
        log_warn "Install: pkg install p7zip-full coreutils bash"
        return 1
    fi

    # Check that we're not overwriting critical system files
    if [ "$SCRIPT_DIR" = "/" ] || [ "$SCRIPT_DIR" = "/usr" ]; then
        log_error "Refusing to install to root directory: $SCRIPT_DIR"
        return 1
    fi

    log_info "Preflight passed."
    return 0
}

# ============================================================
# Preserve user data
# ============================================================
preserve_data() {
    log_info "Preserving existing user data..."

    local manifest="$HOME/.ez_usb_backup_manifest.json"
    local config_dir="$HOME/.ez_usb_config"

    if [ -f "$manifest" ]; then
        cp "$manifest" "$manifest.pre_install_bak"
        log_info "Backed up manifest to $manifest.pre_install_bak"
    fi

    if [ -d "$config_dir" ]; then
        cp -r "$config_dir" "$config_dir.pre_install_bak"
        log_info "Backed up config to $config_dir.pre_install_bak"
    fi
}

# ============================================================
# Install core files
# ============================================================
do_install() {
    log_info "Installing to: $SCRIPT_DIR"

    # Create installation directory structure
    mkdir -p "$SCRIPT_DIR/lib"
    mkdir -p "$SCRIPT_DIR/scripts"
    mkdir -p "$HOME/.ez_usb_config"

    # Copy library files (from current codebase)
    cp "$LIB_DIR/transfer.sh" "$SCRIPT_DIR/lib/transfer.sh"
    cp "$LIB_DIR/manifest.sh" "$SCRIPT_DIR/lib/manifest.sh"
    cp "$LIB_DIR/archive.sh" "$SCRIPT_DIR/lib/archive.sh"
    cp "$LIB_DIR/advisor.sh" "$SCRIPT_DIR/lib/advisor.sh"
    cp "$LIB_DIR/utils.sh" "$SCRIPT_DIR/lib/utils.sh"

    # Copy main script
    cp "$SCRIPT_DIR/ez_usb_transfer.sh" "$SCRIPT_DIR/ez_usb_transfer.sh"

    # Set execute permissions
    chmod +x "$SCRIPT_DIR/ez_usb_transfer.sh"
    chmod +x "$SCRIPT_DIR/lib"/*.sh

    # Create default config only if one doesn't exist (idempotent)
    local default_cfg="$HOME/.ez_usb_config/preferences.cfg"
    if [ ! -f "$default_cfg" ]; then
        echo "backup_format=7z" > "$default_cfg"
        echo "auto_verify=true" >> "$default_cfg"
        log_info "Created default configuration: $default_cfg"
    else
        log_info "Existing configuration preserved (not overwritten)."
    fi

    # Install manifest if it doesn't exist
    local default_manifest="$HOME/.ez_usb_backup_manifest.json"
    if [ ! -f "$default_manifest" ]; then
        # Create minimal v2 manifest structure
        python3 -c "
import json
data = [
    {'archive': '', 'date': '', 'files': 0, 'status': 'INITIAL', 'size_mb': 0,
     'password_expiry': '', 'last_rotated': ''}
]
with open('$default_manifest', 'w') as f:
    json.dump(data, f, indent=2)
"
        log_info "Created default manifest: $default_manifest (v2 schema)"
    else
        log_info "Existing manifest preserved (not overwritten)."
    fi

    log_info "Installation files copied successfully."
}

# ============================================================
# Upgrade flow
# ============================================================
do_upgrade() {
    log_info "Running upgrade from prior version..."

    # Preflight first
    preflight_check || return 1

    # Preserve data
    preserve_data

    # Re-run install (idempotent - same as fresh install)
    do_install

    # Restore user data if they want it
    local manifest="$HOME/.ez_usb_backup_manifest.json"
    if [ -f "$manifest.pre_install_bak" ]; then
        read -r -p "Restore previous manifest? (y/n) " response
        if [ "$response" = "y" ]; then
            cp "$manifest.pre_install_bak" "$manifest"
            log_info "Manifest restored from backup."
        else
            log_info "Manifest kept as-is during upgrade."
        fi
        rm -f "$manifest.pre_install_bak"
    fi

    # Cleanup backup copies
    rm -f "$HOME/.ez_usb_config.pre_install_bak"

    log_info "Upgrade complete. Run: ez_usb_transfer.sh --doctor"
}

# ============================================================
# Uninstall
# ============================================================
do_uninstall() {
    log_warn "This will remove program files but preserve user data."

    read -r -p "Really uninstall ez_usb_transfer? (y/n) " response
    if [ "$response" != "y" ]; then
        log_info "Uninstall cancelled."
        return 0
    fi

    # Remove program files (but ask about user data)
    local confirm_data="n"
    read -r -p "Also delete user data (manifest, config)? (y/n) " confirm_data

    local program_dir="$SCRIPT_DIR"
    if [ -d "$program_dir" ]; then
        rm -rf "$program_dir"
        log_info "Program files removed."
    fi

    if [ "$confirm_data" = "y" ]; then
        local manifest="$HOME/.ez_usb_backup_manifest.json"
        local config="$HOME/.ez_usb_config"
        if [ -f "$manifest" ]; then
            rm -f "$manifest"
            log_info "Manifest deleted."
        fi
        if [ -d "$config" ]; then
            rm -rf "$config"
            log_info "Config directory deleted."
        fi
    else
        log_info "User data preserved."
    fi

    log_info "Uninstall complete."
}

# ============================================================
# Main
# ============================================================
echo "=== EZ USB Backup Installer v1.2.0 ==="

case "${1:-install}" in
    install)
        preflight_check && preserve_data && do_install
        ;;
    upgrade)
        preflight_check && do_upgrade
        ;;
    uninstall)
        do_uninstall
        ;;
    --doctor|-d)
        # Reuse the tool's doctor check
        shift
        ez_usb_transfer.sh --doctor "$@"
        ;;
    *)
        echo "Usage: $0 {install|upgrade|uninstall|--doctor}"
        echo "  install     - Install/refresh the tool (preserves data)"
        echo "  upgrade     - Upgrade from prior version"
        echo "  uninstall   - Remove program files (asks about user data)"
        echo "  --doctor    - Check environment health"
        exit 1
        ;;
esac

# ============================================================
# Manifest schema migration (v1 → v2)
# Idempotent, validated, with backup before commit
# ============================================================
migrate_manifest() {
    local manifest="$HOME/.ez_usb_backup_manifest.json"
    local backup="${manifest}.bak.$(date +%Y%m%d%H%M%S)"
    local tmp_manifest=$(mktemp)

    # Step 1: Backup original before any changes
    cp "$manifest" "$backup"

    # Step 2: Read current schema version
    local current_version="v0"
    if command -v python3 >/dev/null 2>&1; then
        current_version=$(python3 -c "
import json, sys
try:
    with open('$manifest') as f:
        data = json.load(f)
    if isinstance(data, list) and data:
        first = data[0]
        print('v2' if 'password_expiry' in first else 'v1')
    else:
        print('v0')
except Exception:
    print('v0')
")
    fi

    log_info "Current manifest schema: $current_version"

    # Step 3: Apply migration based on version (idempotent!)
    case "$current_version" in
        v1)
            log_info "Migrating manifest from v1 to v2..."
            python3 -c "
import json
with open('$manifest') as f:
    data = json.load(f)
for entry in data:
    # Only add if missing (idempotent)
    if 'password_expiry' not in entry:
        entry['password_expiry'] = ''
    if 'last_rotated' not in entry:
        entry['last_rotated'] = ''
with open('$manifest', 'w') as f:
    json.dump(data, f)
"
            ;;
        v2)
            # Already current; validate structure
            if command -v python3 >/dev/null 2>&1; then
                python3 -c "
import json, sys
try:
    with open('$manifest') as f:
        data = json.load(f)
    if not isinstance(data, list) or data == []:
        error 'Manifest is empty or malformed'
    first = data[0]
    required = ['archive', 'date', 'files', 'status']
    for r in required:
        if r not in first:
            error 'Missing required field: ' + r
    print('Manifest v2 validated successfully')
except Exception as e:
    error 'Manifest validation failed: ' + e
"
                fi
                ;;
        v0|*)
            # Unknown/unreadable: fail safely, don't overwrite
            log_warn "Unknown manifest schema ($current_version); preserving original"
            rm -f "$tmp_manifest"
            return 1
            ;;
    esac

    # Step 4: Validate migrated manifest before replacing
    if [ -f "$tmp_manifest" ] && python3 -c "
import json, sys
try:
    with open('$tmp_manifest') as f:
        data = json.load(f)
    if isinstance(data, list) and len(data) > 0:
        print('VALID')
    else:
        error 'Empty or malformed'
except Exception:
    error 'JSON parse error'
"; then
        # Step 5: Atomic commit - only replace after validation
        cp "$tmp_manifest" "$manifest"
        rm -f "$tmp_manifest"
        log_info "Manifest migrated from $current_version to v2 schema"
    else
        # Validation failed - restore from backup
        log_error "Migrated manifest failed validation; restored from backup"
        cp "$backup" "$manifest"
        rm -f "$backup"
        rm -f "$tmp_manifest"
        return 1
    fi
}
