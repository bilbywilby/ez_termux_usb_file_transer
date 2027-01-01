#!/usr/bin/env bash
# usb_monitor.sh - Simple USB drive detector
# Detects mounted USB/exFAT drives using mount and lsblk
# Poll-based (no inotify dependency)

set -euo pipefail

# Configuration
POLL_INTERVAL=${USB_MONITOR_INTERVAL:-5}  # seconds between checks (default 5s)
LOG_FILE="${USB_MONITOR_LOG:-$HOME/.usb_monitor.log}"

# Track last detected drives
LAST_DRIVES=""

log() {
    local msg="$1"
    local ts
    ts=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$ts] $msg" >> "$LOG_FILE"
}

# Detect mounted USB drives (vfat, exfat, ntfs)
detect_drives() {
    local drives=""

    # Method 1: Check mount output
    while IFS= read -r line; do
        # Skip header line
        echo "$line" | grep -q '^filesystem' && continue

        # Get mount point (typically column 3 in mount output)
        mp=$(echo "$line" | awk '{print $3}')
        ft=$(echo "$line" | awk '{print $5}')

        # Check if it's a USB filesystem
        if echo "$ft" | grep -qi -E 'vfat|exfat|ntfs|fusermsdos'; then
            # Skip if already in our list
            if echo "$LAST_DRIVES" | grep -qF "$mp"; then
                continue
            fi

            # Validate mount point exists
            if [ -d "$mp" ] 2>/dev/null; then
                drives="${drives}${mp}|"
                log "Detected USB drive: $mp"
            fi
        fi
    done < <(mount 2>/dev/null)

    # Method 2: Fallback to lsblk if mount doesn't reveal USBs
    if [ -z "$drives" ]; then
        while read -r line; do
            # Skip header
            echo "$line" | grep -q '^NAME' && continue

            mp=$(echo "$line" | awk '{print $4}')
            ft=$(echo "$line" | awk '{print $2}')

            if echo "$ft" | grep -qi -E 'vfat|exfat|ntfs'; then
                if [ -n "$mp" ] && [ "$mp" != "MP" ]; then
                    if echo "$LAST_DRIVES" | grep -qF "$mp"; then
                        continue
                    fi
                    if [ -d "$mp" ] 2>/dev/null; then
                        drives="${drives}${mp}|"
                        log "Detected USB drive via lsblk: $mp"
                    fi
                fi
            fi
        done < <(lsblk -f -o NAME,FSTYPE,MOUNTPOINT 2>/dev/null)
    fi

    echo "$drives"
}

# Check once and exit
check_once() {
    DRIVES=$(detect_drives)
    if [ -n "$DRIVES" ]; then
        echo "USB drives detected:"
        echo "$DRIVES" | tr '|' '\n' | while read -r drive; do
            [ -n "$drive" ] && echo "  - $drive"
        done
        log "USB check: drives found"
    else
        echo "No USB drives detected"
        log "USB check: no drives found"
    fi
    exit 0
}

# Polling loop
poll_loop() {
    echo "USB Monitor started (polling every ${POLL_INTERVAL}s)"
    log "USB Monitor started (interval: ${POLL_INTERVAL}s)"

    while true; do
        DRIVES=$(detect_drives)

        if [ -n "$DRIVES" ]; then
            # New drives detected
            for drive in $(echo "$DRIVES" | tr '|' ' '); do
                [ -n "$drive" ] && drive=$(echo "$drive" | sed 's/|$//')
                if [ -n "$drive" ]; then
                    log "USB event: drive $drive mounted"
                    echo "USB drive detected: $drive"
                    # Could trigger: ./ez_usb_transfer.sh --quick --dest "$drive"
                fi
            done
        fi

        LAST_DRIVES="$DRIVES"
        sleep "$POLL_INTERVAL"
    done
}

# Main entry point
case "${1:-check}" in
    check)
        check_once
        ;;
    poll)
        poll_loop
        ;;
    --once)
        check_once
        ;;
    --poll)
        poll_loop
        ;;
    *)
        echo "Usage: $0 {check|poll|--once|--poll}"
        echo "  check   - Check for USB drives once and exit"
        echo "  poll    - Start polling loop (runs until interrupted)"
        exit 1
        ;;
esac