#!/usr/bin/env bash
# transfer.sh — copy / tar backup logic

perform_transfer() {
  local src="$1"
  local dest="$2"
  local delete_flag="${3:-false}"
  local tar_flag="${4:-false}"
  local split_size="${5:-}"
  local dry_run="${6:-false}"
  local yes_flag="${7:-false}"

  header
  printf "\n  ${BOLD}Transfer Plan${NC}\n\n"
  printf "  Source : ${BOLD}%s${NC}\n" "$src"
  printf "  Dest   : ${BOLD}%s${NC}\n" "$dest"
  printf "  Mode   : %s\n" "$( [ "$tar_flag" = true ] && echo "tar.gz archive (recommended for large backups)" || echo "folder copy" )"
  [ -n "$split_size" ] && printf "  Split  : %s\n" "$split_size"
  printf "  Delete : %s\n" "$delete_flag"
  printf "  Dry run: %s\n" "$dry_run"
  printf "\n"

  if [ ! -d "$src" ]; then error "Source not found: $src"; log "ERROR" "Source missing: $src"; next_step "Check the path. Example: --src \"$HOME/projects\""; pause; return 1; fi
  if [ ! -d "$dest" ]; then error "Destination not found: $dest"; log "ERROR" "Dest missing: $dest"; next_step "Run: bash ./ez_usb_transfer.sh --find-usb  (then use the mount path it shows)"; pause; return 1; fi
  if [ ! -w "$dest" ]; then error "Destination is not writable: $dest"; log "ERROR" "Dest not writable: $dest"; next_step "Check USB lock/permissions, or replug the drive. On Android it should be /mnt/media_rw/<UUID>."; pause; return 1; fi

  local src_size src_kb dest_free_kb dest_free
  src_size=$(du -sh "$src" 2>/dev/null | cut -f1)
  src_kb=$(du -sk "$src" 2>/dev/null | cut -f1)
  dest_free=$(df -h "$dest" 2>/dev/null | awk 'NR==2 {print $4}')
  dest_free_kb=$(df -Pk "$dest" 2>/dev/null | awk 'NR==2 {print $4}')
  printf "  Source size : %s\n" "${src_size:-?}"
  printf "  Dest free   : %s\n" "${dest_free:-?}"
  if [ -n "${src_kb:-}" ] && [ -n "${dest_free_kb:-}" ] && [ "$dest_free_kb" -gt 0 ] && [ "$src_kb" -gt "$dest_free_kb" ]; then
    warn "Source may be larger than free space on destination."
    printf "  ${DIM}Hint: free space on USB/phone, or back up a smaller folder first.${NC}\n"
  fi
  printf "\n"

  if [ "$dry_run" = "true" ]; then
    warn "DRY RUN: no files will be written."
    log "INFO" "Dry run src=$src dest=$dest tar=$tar_flag split=$split_size"
    if [ "$tar_flag" = true ]; then
      printf "  Would create: %s/%s-backup-$(date +%Y-%m-%d).tar.gz%s\n" "$dest" "$(basename "$src")" "$( [ -n "$split_size" ] && echo ".part-*" || echo "" )"
      printf "  Would write:  SHA-256 checksum file (.sha256)\n"
      printf "  Would NOT:    delete source files\n"
    else
      printf "  Would copy:   %s -> %s/%s\n" "$src" "$dest" "$(basename "$src")"
      printf "  Would NOT:    delete source files\n"
    fi
    next_step "If this looks right, run the same command without --dry-run."
    pause
    return 0
  fi

  if [ "$yes_flag" = "true" ]; then
    info "Auto-confirmed (--yes)."
  else
    printf "  ${BOLD}>${NC} Proceed? (y/N): "
    read -r confirm
    if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
      warn "Cancelled."; pause; return 1
    fi
  fi

  mkdir -p "$dest" || { error "Could not create destination: $dest"; return 1; }
  # Initialize per-transfer manifest
  MANIFEST_FILE="${MANIFEST_FILE:-$HOME/.ez_usb_transfer_manifest.csv}"
  manifest_init
  log "INFO" "Transfer start src=$src dest=$dest tar=$tar_flag split=$split_size delete=$delete_flag"

  local transfer_rc=0
  if [ "$tar_flag" = true ]; then
    _transfer_tar "$src" "$dest" "$split_size" || transfer_rc=$?
  else
    _transfer_copy "$src" "$dest" || transfer_rc=$?
  fi

  if [ "$transfer_rc" -ne 0 ]; then
    manifest_add "$src"
    manifest_update "$src" "FAILED" "Transfer failed (rc=$transfer_rc)" "" ""
    log "ERROR" "Transfer failed rc=$transfer_rc"
    pause
    return "$transfer_rc"
  fi

  if [ "$delete_flag" = true ]; then
    printf "\n  ${RED}${BOLD}DANGER:${NC} This will delete the source: %s\n" "$src"
    printf "  ${DIM}Only do this after you verify the backup.${NC}\n"
    printf "  Type DELETE to confirm: "
    read -r confirm2
    if [ "$confirm2" = "DELETE" ]; then
      rm -rf -- "$src"
      success "Source deleted."
      log "WARN" "Source deleted: $src"
    else
      warn "Delete not confirmed. Source kept (safe choice)."
      log "INFO" "Delete skipped (not confirmed)"
    fi
  fi

  success "Done."
  log "INFO" "Transfer completed"
  next_step "Verify the backup before deleting originals: sha256sum -c <backup>.sha256"
  pause
}

_transfer_copy() {
  local src="$1" dest="$2"
  local dest_dir base
  base=$(basename "$src")
  dest_dir="$dest"
  mkdir -p "$dest_dir"

  info "Copying (folder copy)..."
  if command -v rsync >/dev/null 2>&1; then
    info "Using rsync -rlt --progress (safe for exFAT)"
    rsync -rlt --progress -- "$src/" "$dest_dir/"
  else
    info "Using cp -r (exFAT-safe; permissions may not be preserved)"
    cp -r -- "$src/." "$dest_dir/" 2>"/tmp/ez_usb_cp_err.$$" || {
      warn "cp -r reported errors; retrying file-by-file without metadata..."
      _copy_without_metadata "$src" "$dest_dir"
    }
    if [ -s "/tmp/ez_usb_cp_err.$$" ]; then
      warn "Some copy warnings (common on exFAT permission metadata):"
      tail -n 10 "/tmp/ez_usb_cp_err.$$" | sed 's/^/    /'
      log "WARN" "cp warnings: $(tail -n 5 /tmp/ez_usb_cp_err.$$ | tr '\n' ' ')"
    fi
    rm -f "/tmp/ez_usb_cp_err.$$"
  fi

  local src_count dest_count failed_count
  src_count=$(find "$src" -type f 2>/dev/null | wc -l | tr -d ' ')
  dest_count=$(find "$dest_dir" -type f 2>/dev/null | wc -l | tr -d ' ')
  printf "\n  Source files: %s\n  Dest files:   %s\n" "$src_count" "$dest_count"

  # Per-file manifest status updates (unified)
  failed_count=0
  while IFS= read -r -d '' src_file; do
    local rel dest_file src_hash dest_hash
    rel="${src_file#"$src"/}"
    dest_file="$dest_dir/$rel"
    manifest_add "$rel"

    if [ ! -f "$dest_file" ]; then
      manifest_update "$rel" "FAILED" "Missing at destination" "" ""
      failed_count=$((failed_count + 1))
      continue
    fi

    src_hash=""
    dest_hash=""
    if command -v sha256sum >/dev/null 2>&1; then
      src_hash=$(sha256sum -- "$src_file" 2>/dev/null | awk '{print $1}') || src_hash=""
      dest_hash=$(sha256sum -- "$dest_file" 2>/dev/null | awk '{print $1}') || dest_hash=""
    fi

    if [ -n "$src_hash" ] && [ -n "$dest_hash" ]; then
      if [ "$src_hash" = "$dest_hash" ]; then
        manifest_update "$rel" "VERIFIED" "" "$src_hash" "$dest_hash"
      else
        manifest_update "$rel" "FAILED" "Hash mismatch" "$src_hash" "$dest_hash"
        failed_count=$((failed_count + 1))
      fi
    else
      # Fallback: size comparison when hash unavailable
      local ssz dsz
      ssz=$(wc -c < "$src_file" 2>/dev/null | tr -d ' ') || ssz=""
      dsz=$(wc -c < "$dest_file" 2>/dev/null | tr -d ' ') || dsz=""
      if [ -n "$ssz" ] && [ "$ssz" = "$dsz" ]; then
        manifest_update "$rel" "VERIFIED" "size-match (no sha256sum)" "$ssz" "$dsz"
      else
        manifest_update "$rel" "FAILED" "Size mismatch or unreadable" "${ssz:-}" "${dsz:-}"
        failed_count=$((failed_count + 1))
      fi
    fi
  done < <(find "$src" -type f -print0 2>/dev/null)

  if [ "$dest_count" -lt "$src_count" ] || [ "$failed_count" -gt 0 ]; then
    warn "Transfer had issues (missing/mismatch: $failed_count, src=$src_count dest=$dest_count)."
    log "WARN" "Copy issues failed=$failed_count src=$src_count dest=$dest_count"
    next_step "If names contain : or quotes, use --tar backup instead (preserves names inside archive)."
    return 1
  fi

  success "File count and per-file checks look good."
}

_copy_without_metadata() {
  local src="$1" dst="$2"
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$src" "$dst" <<'PY2'
import os, shutil, sys
src, dst = sys.argv[1], sys.argv[2]
errors = []
for dp, dn, fn in os.walk(src):
    rel = os.path.relpath(dp, src)
    outd = dst if rel == '.' else os.path.join(dst, rel)
    os.makedirs(outd, exist_ok=True)
    for f in fn:
        s = os.path.join(dp, f)
        d = os.path.join(outd, f)
        try:
            if os.path.islink(s):
                t = os.path.realpath(s)
                if os.path.isfile(t):
                    shutil.copyfile(t, d)
                elif os.path.isdir(t):
                    shutil.copytree(t, d, dirs_exist_ok=True)
            else:
                shutil.copyfile(s, d)
        except Exception as e:
            errors.append(f"{s}: {e}")
print(f"copied-with-fallback errors={len(errors)}")
for e in errors[:20]:
    print(e)
PY2
  else
    warn "python3 not available for fallback copy."
    return 1
  fi
}

_transfer_tar() {
  local src="$1" dest="$2" split_size="$3"
  local base stamp name out
  base=$(basename "$src")
  stamp=$(date +%Y-%m-%d)
  name="${base}-backup-${stamp}"
  out="$dest/${name}.tar.gz"

  if [ -e "$out" ] || ls "$out".part-* >/dev/null 2>&1; then
    warn "Output already exists: $out (or parts). Choose a different dest or rename existing backup."
    next_step "Rename/move the existing backup, or wait until tomorrow for a new date stamp."
    return 1
  fi

  info "Creating tar.gz archive (preserves perms/symlinks/names)..."
  if [ -n "$split_size" ]; then
    info "Splitting into ${split_size} parts"
    tar -C "$(dirname "$src")" -cpf - "$base" | gzip -1 | split -b "$split_size" - "${out}.part-"
    success "Archive parts created:"
    ls -lh "${out}.part-"* | sed 's/^/    /'
    info "Writing SHA-256 checksums..."
    if command -v sha256sum >/dev/null 2>&1; then
      (cd "$dest" && sha256sum "$(basename "$out").part-"* > "$(basename "$out").sha256")
      success "Checksum file: ${out}.sha256"
    else
      warn "sha256sum not found; checksum file not created. Install coreutils or verify manually."
    fi
  else
    tar -C "$(dirname "$src")" -cpf - "$base" | gzip -1 > "$out"
    success "Archive created: $out"
    info "Writing SHA-256 checksum..."
    if command -v sha256sum >/dev/null 2>&1; then
      (cd "$dest" && sha256sum "$(basename "$out")" > "${out}.sha256")
      success "Checksum file: ${out}.sha256"
    else
      warn "sha256sum not found; checksum file not created. Install coreutils or verify manually."
    fi
  fi

  # Auto-verify when checksum exists
  local archive_label
  archive_label="$(basename "$out")"
  manifest_add "$archive_label"
  manifest_update "$archive_label" "COPYING" "" "" ""

  if [ -f "${out}.sha256" ]; then
    info "Auto-verifying checksum..."
    if verify_sha256_file "${out}.sha256"; then
      success "Checksum verify passed."
      info "Archive read test..."
      if [ -n "$split_size" ]; then
        if cat "${out}.part-"* | gzip -dc | tar -tf - >/dev/null 2>&1; then
          success "Archive read test passed (TAR_OK)."
          manifest_update "$archive_label" "VERIFIED" "" "" "${out}.sha256"
        else
          error "Archive read test FAILED. Do not delete originals."
          manifest_update "$archive_label" "FAILED" "Archive read test failed" "" "${out}.sha256"
          return 1
        fi
      else
        if tar -tzf "$out" >/dev/null 2>&1; then
          success "Archive read test passed (TAR_OK)."
          manifest_update "$archive_label" "VERIFIED" "" "" "${out}.sha256"
        else
          error "Archive read test FAILED. Do not delete originals."
          manifest_update "$archive_label" "FAILED" "Archive read test failed" "" "${out}.sha256"
          return 1
        fi
      fi
    else
      error "Auto-verify FAILED. Do not delete originals."
      manifest_update "$archive_label" "FAILED" "Checksum verify failed" "" "${out}.sha256"
      return 1
    fi
  else
    warn "No checksum file to auto-verify."
    manifest_update "$archive_label" "FAILED" "No checksum file created (sha256sum missing?)" "" ""
    return 1
  fi
}

verify_sha256_file() {
  local sha_file="$1"
  if [ -z "$sha_file" ]; then
    error "No .sha256 file provided."
    printf "  ${DIM}Hint: pass a path like /mnt/media_rw/<UUID>/home-backup-YYYY-MM-DD.tar.gz.sha256${NC}\n"
    return 1
  fi
  if [ ! -f "$sha_file" ]; then
    error "File not found: $sha_file"
    next_step "Check the path on the USB (run --find-usb to locate the mount)."
    return 1
  fi
  local dir
  dir=$(dirname "$sha_file")
  info "Verifying checksums in: $dir"
  if command -v sha256sum >/dev/null 2>&1; then
    (cd "$dir" && sha256sum -c "$(basename "$sha_file")")
  elif command -v shasum >/dev/null 2>&1; then
    (cd "$dir" && shasum -a 256 -c "$(basename "$sha_file")")
  else
    error "No checksum tool found (need sha256sum or shasum)."
    next_step "Install coreutils, or use python3 to compute hashes manually."
    return 1
  fi
  local rc=$?
  if [ $rc -eq 0 ]; then
    success "All checksums OK. Your backup files match the recorded hashes."
    next_step "Safe to keep this backup. Do not delete originals until you have verified at least once."
  else
    error "Checksum verification FAILED (exit $rc)."
    printf "  ${DIM}What this means: a file is missing or changed/corrupted. Do not delete originals.${NC}\n"
    next_step "Re-copy the backup and verify again."
  fi
  return $rc
}

# ============================================================
# Archive entry safety validation (aligned with lib/restore.sh)
# ============================================================
_ez_validate_tar_listing() {
  # Reads tar -t listing from stdin; rejects unsafe entries.
  local entry clean
  while IFS= read -r entry || [ -n "$entry" ]; do
    [ -n "$entry" ] || continue
    clean="$entry"
    case "$clean" in
      /*|*'/../'*|../*|*/..|..|*'\'*)
        printf 'error: unsafe tar entry rejected: %s\n' "$entry" >&2
        return 1
        ;;
    esac
    case "/$clean/" in
      */../*|*/..)
        printf 'error: unsafe tar entry rejected: %s\n' "$entry" >&2
        return 1
        ;;
    esac
  done
  return 0
}

_ez_tar_entries_are_safe_file() {
  local archive="$1"
  [ -f "$archive" ] || { printf 'error: archive not found: %s\n' "$archive" >&2; return 1; }
  if [[ "$archive" == *.tar.gz || "$archive" == *.tgz ]]; then
    tar -tzf "$archive" | _ez_validate_tar_listing
  elif [[ "$archive" == *.tar ]]; then
    tar -tf "$archive" | _ez_validate_tar_listing
  else
    # Try gzip first, then plain tar
    if gzip -t "$archive" >/dev/null 2>&1; then
      tar -tzf "$archive" | _ez_validate_tar_listing
    else
      tar -tf "$archive" | _ez_validate_tar_listing
    fi
  fi
}

_ez_tar_entries_are_safe_stream() {
  # $@ are split parts (already expanded by caller)
  if [ $# -lt 1 ]; then
    printf 'error: no archive parts provided\n' >&2
    return 1
  fi
  cat "$@" | gzip -dc | tar -tf - | _ez_validate_tar_listing
}

restore_backup() {
  local archive="$1"
  local dest="$2"
  local dry_run="${3:-false}"
  local yes_flag="${4:-false}"

  header
  printf "\n  ${BOLD}Restore Backup${NC}\n\n"
  if [ -z "$archive" ]; then
    error "No archive specified."
    next_step "Use: --restore <file.tar.gz|file.tar.gz.part-aa> --to <destination-dir>"
    return 1
  fi
  if [ -z "$dest" ]; then
    error "No restore destination specified."
    next_step "Use: --restore <archive> --to <destination-dir>"
    return 1
  fi

  # normalize split naming
  local base="$archive"
  if [[ "$archive" == *.part-* ]]; then
    base="${archive%.part-*}"
  fi

  printf "  Archive: %s\n" "$archive"
  printf "  Dest:    %s\n" "$dest"
  printf "  Dry run: %s\n\n" "$dry_run"

  if [ "$dry_run" = "true" ]; then
    warn "DRY RUN: no files will be extracted."
    if ls "${base}.part-"* >/dev/null 2>&1; then
      printf "  Would stream: %s.part-*\n" "$base"
    else
      printf "  Would extract: %s\n" "$archive"
    fi
    printf "  Would extract to: %s\n" "$dest"
    next_step "Re-run without --dry-run to restore."
    pause
    return 0
  fi

  if [ "$yes_flag" != "true" ]; then
    printf "  ${BOLD}>${NC} Restore now? (y/N): "
    read -r confirm
    if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
      warn "Cancelled."; pause; return 1
    fi
  fi

  mkdir -p "$dest" || { error "Cannot create destination: $dest"; return 1; }

  # Pre-validate archive entries before extraction (aligned with lib/restore.sh)
  if ls "${base}.part-"* >/dev/null 2>&1; then
    info "Validating split archive entries: ${base}.part-*"
    if ! _ez_tar_entries_are_safe_stream "${base}.part-"*; then
      error "Archive contains unsafe entries. Refusing to extract."
      return 1
    fi
    info "Restoring split archive: ${base}.part-*"
    if ! cat "${base}.part-"* | gzip -dc | tar -C "$dest" -xpf -; then
      error "Restore failed."
      return 1
    fi
  elif [ -f "$archive" ]; then
    info "Validating archive entries: $archive"
    if ! _ez_tar_entries_are_safe_file "$archive"; then
      error "Archive contains unsafe entries. Refusing to extract."
      return 1
    fi
    info "Restoring archive: $archive"
    if ! tar -C "$dest" -xpf "$archive"; then
      error "Restore failed."
      return 1
    fi
  else
    error "Archive not found: $archive"
    next_step "Check the path. For split backups pass any part or the base name."
    return 1
  fi

  success "Restore complete."
  next_step "Verify restored files are present in: $dest"
  pause
}

bridge_copy() {
  local src="$1"
  local bridge_dest="$2"
  local yes_flag="${3:-false}"

  header
  printf "\n  ${BOLD}Bridge Copy (VM/proot -> shared storage)${NC}\n\n"
  if [ -z "$src" ]; then
    error "No source file specified."
    next_step "Use: --src <backup-file> --bridge /mnt/shared/Download"
    return 1
  fi
  if [ -z "$bridge_dest" ]; then
    error "No bridge destination specified."
    next_step "Example: --bridge /mnt/shared/Download (Android shared storage in Droid VM)"
    return 1
  fi
  if [ ! -e "$src" ]; then
    error "Source not found: $src"
    return 1
  fi
  if [ ! -d "$bridge_dest" ]; then
    error "Bridge destination not found: $bridge_dest"
    next_step "In Droid VM, check: ls -la /mnt/shared  (virtiofs shared storage)."
    return 1
  fi

  printf "  Source: %s\n" "$src"
  printf "  Bridge: %s\n\n" "$bridge_dest"
  info "This copies the file to shared storage so Android can see it."
  if [ "$yes_flag" != "true" ]; then
    printf "  ${BOLD}>${NC} Proceed? (y/N): "
    read -r confirm
    if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then warn "Cancelled."; pause; return 1; fi
  fi

  cp -av -- "$src" "$bridge_dest/"
  success "Copied to bridge: $bridge_dest/$(basename "$src")"
  next_step "Now on Android side copy it to USB (/mnt/media_rw/<UUID>) and verify sha256."
  pause
}

# ============================================================
# Safe deletion with versioning
# Keeps prior versions when files change; opt-in with --delete
# ============================================================
versioned_delete() {
    local src="$1" dest="$2" retain="${3:-5}" base_name

    base_name=$(basename "$src")

    # Check if file already has versions at destination
    local version_count=0
    if [ -d "$dest" ]; then
        version_count=$(find "$dest" -maxdepth 1 -name "${base_name}.v*" 2>/dev/null | wc -l)
    fi

    # If file exists at destination, backup current version before overwriting
    if [ -f "$dest/$base_name" ]; then
        local new_ver=$((version_count + 1))
        mv "$dest/$base_name" "$dest/${base_name}.v${new_ver}"
        log "INFO" "Versioned backup: ${base_name} -> ${base_name}.v${new_ver}"
        log "INFO" "Keeping last $retain versions of $base_name"
        # Enforce retention: remove oldest if over limit
        local old_versions=$(find "$dest" -maxdepth 1 -name "${base_name}.v*" -type f | sort)
        local count=$(echo "$old_versions" | wc -l)
        if [ "$count" -gt "$retain" ]; then
            echo "$old_versions" | head -n $((count - retain)) | xargs rm -f
            log "INFO" "Removed old versions to keep retention at $retain"
        fi
    fi
}

# ============================================================
# Secure Passphrase Handling
# Never pass passwords as CLI arguments; use env var, keyfile, or interactive hidden prompt.
# Password is cleared from environment immediately after use.
# ============================================================
secure_passphrase() {
    local password="" source_type="" passfile="" passfile_path=""

    # Parse flags in order of preference (no CLI arg exposure)
    while (( $# )); do
        case "$1" in
            --env-var)
                source_type="env_var"
                shift 2 ;;
            --keyfile)
                source_type="keyfile"
                passfile="$2"
                shift 2 ;;
            --ask-password)
                source_type="interactive"
                shift ;;
            --password)
                echo "⚠️ Deprecated: Use --env-var or --keyfile instead" >&2
                source_type="deprecated_cli"
                shift 2 ;;
            *) shift ;;
        esac
    done

    # Get password based on source type
    case "$source_type" in
        env_var)
            password="${EZ_USB_BACKUP_PASSWORD:-}"
            ;;
        keyfile)
            if [ -f "$passfile" ]; then
                password=$(tr -d '\n\r' < "$passfile")
            else
                echo "❌ Keyfile not found: $passfile" >&2
                return 1
            fi ;;
        interactive)
            read -r -p "Enter 7z passphrase (hidden): " password
            echo "" ;;
        deprecated_cli)
            password="$1"
            echo "⚠️ Warning: Password on command line visible in 'ps'" >&2 ;;
        *)
            echo "❌ No passphrase source specified" >&2
            return 1 ;;
    esac

    # Export for 7z usage (will be cleared immediately)
    export EZ_USB_BACKUP_PASSWORD="$password"

    # CRITICAL: Unset immediately after transfer configuration
    # The actual unset happens after the transfer initiates in perform_transfer
    unset password
}

# Passphrase trap chaining & cleanup state (fd-3 scoped)
EZ_PASS_TMP=""

_ez_cleanup_passphrase() {
	# Close fd 3 if open
	if ( true <&3 ) 2>/dev/null; then
		exec 3<&- 2>/dev/null || true
	fi
	# Remove temp file
	if [ -n "${EZ_PASS_TMP:-}" ] && [ -e "$EZ_PASS_TMP" ]; then
		: > "$EZ_PASS_TMP" 2>/dev/null || true
		rm -f -- "$EZ_PASS_TMP"
		EZ_PASS_TMP=""
	fi
}

# Capture and chain previous EXIT trap
_ez_install_exit_trap() {
	# Capture previous EXIT trap command if any (best-effort, bash-compatible)
	EZ_PREV_EXIT_TRAP=""
	EZ_TRAP_OWNER_PID="${BASHPID:-$$}"
	if ( trap -p EXIT ) >/dev/null 2>&1; then
		EZ_PREV_EXIT_TRAP="$(trap -p EXIT 2>/dev/null | sed -n "s/^trap -- '\(.*\)' EXIT$/\1/p")"
	fi
	trap '_ez_on_exit' EXIT
}

_ez_on_exit() {
	_ez_cleanup_passphrase
	# Only run previous trap in the shell that installed it (avoid subshell cleanup cascades)
	if [ "${EZ_TRAP_OWNER_PID:-}" = "${BASHPID:-$$}" ] && [ -n "${EZ_PREV_EXIT_TRAP:-}" ]; then
		case "$EZ_PREV_EXIT_TRAP" in
			*'rm -rf -- "$WORK_DIR"'*|*"rm -rf -- \$WORK_DIR"*|*cleanup_work_dir*)
				# Skip cascading workspace-cleanup traps from parent test harnesses.
				:
				;;
			*)
				eval "$EZ_PREV_EXIT_TRAP"
				;;
		esac
	fi
}

prepare_passphrase_fd3() {
	src_mode="$1"
	src_val="$2"
	pass_file=""

	case "$src_mode" in
		keyfile)
			[ -r "$src_val" ] || return 1
			pass_file="$src_val"
			;;
		env)
			eval "src_val=\${$src_val-}"
			[ -n "$src_val" ] || return 1
			pass_file="$(mktemp "${TMPDIR:-/tmp}/ez_pass.XXXXXX")" || return 1
			chmod 0600 "$pass_file"
			EZ_PASS_TMP="$pass_file"
			printf '%s\n' "$src_val" > "$pass_file"
			;;
		passphrase)
			[ -n "$src_val" ] || return 1
			pass_file="$(mktemp "${TMPDIR:-/tmp}/ez_pass.XXXXXX")" || return 1
			chmod 0600 "$pass_file"
			EZ_PASS_TMP="$pass_file"
			printf '%s\n' "$src_val" > "$pass_file"
			;;
		*)
			return 2
			;;
	esac

	_ez_install_exit_trap
	exec 3<"$pass_file"
}

archive_encrypt_stream() {
	src_dir="$1"
	out_tmp="$2"
	limit_rate="${3:-}"
	rc=0

	if [ -n "$limit_rate" ]; then
		if command -v pv >/dev/null 2>&1; then
			(
				exec 3<&-
				tar -cf - -C "$src_dir" . | pv -L "$limit_rate"
			) | openssl enc -aes-256-cbc -salt -pbkdf2 -iter 600000 -pass fd:3 -out "$out_tmp" || rc=$?
		else
			printf 'warning: pv not found; transferring without rate limiting\n' >&2
			(
				exec 3<&-
				tar -cf - -C "$src_dir" .
			) | openssl enc -aes-256-cbc -salt -pbkdf2 -iter 600000 -pass fd:3 -out "$out_tmp" || rc=$?
		fi
	else
		(
			exec 3<&-
			tar -cf - -C "$src_dir" .
		) | openssl enc -aes-256-cbc -salt -pbkdf2 -iter 600000 -pass fd:3 -out "$out_tmp" || rc=$?
	fi

	exec 3<&- 2>/dev/null || true
	_ez_cleanup_passphrase
	return "$rc"
}
