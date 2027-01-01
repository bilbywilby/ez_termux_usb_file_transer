#!/usr/bin/env bash
# transfer.sh — copy / tar backup logic

perform_transfer() {
  local src="$1"
  local dest="$2"
  local delete_flag="${3:-false}"
  local tar_flag="${4:-false}"
  local split_size="${5:-}"

  header
  printf "\n  ${BOLD}Transfer Plan${NC}\n\n"
  printf "  Source : ${BOLD}%s${NC}\n" "$src"
  printf "  Dest   : ${BOLD}%s${NC}\n" "$dest"
  printf "  Mode   : %s\n" "$( [ "$tar_flag" = true ] && echo "tar.gz archive" || echo "folder copy" )"
  [ -n "$split_size" ] && printf "  Split  : %s\n" "$split_size"
  printf "  Delete : %s\n" "$delete_flag"
  printf "\n"

  if [ ! -d "$src" ]; then error "Source not found: $src"; log "ERROR" "Source missing: $src"; pause; return 1; fi
  if [ ! -d "$dest" ]; then error "Destination not found: $dest"; log "ERROR" "Dest missing: $dest"; pause; return 1; fi

  local src_size
  src_size=$(du -sh "$src" 2>/dev/null | cut -f1)
  local dest_free
  dest_free=$(df -h "$dest" 2>/dev/null | awk 'NR==2 {print $4}')
  printf "  Source size : %s\n" "${src_size:-?}"
  printf "  Dest free   : %s\n" "${dest_free:-?}"
  printf "\n"

  printf "  ${BOLD}>${NC} Proceed? (y/N): "
  read -r confirm
  if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
    warn "Cancelled."; pause; return 1
  fi

  mkdir -p "$dest"
  log "INFO" "Transfer start src=$src dest=$dest tar=$tar_flag split=$split_size delete=$delete_flag"

  if [ "$tar_flag" = true ]; then
    _transfer_tar "$src" "$dest" "$split_size" || return 1
  else
    _transfer_copy "$src" "$dest" || return 1
  fi

  if [ "$delete_flag" = true ]; then
    printf "\n  ${RED}${BOLD}DANGER:${NC} This will delete the source: %s\n" "$src"
    printf "  Type DELETE to confirm: "
    read -r confirm2
    if [ "$confirm2" = "DELETE" ]; then
      rm -rf -- "$src"
      success "Source deleted."
      log "WARN" "Source deleted: $src"
    else
      warn "Delete not confirmed. Source kept."
      log "INFO" "Delete skipped (not confirmed)"
    fi
  fi

  success "Done."
  log "INFO" "Transfer completed"
  pause
}

_transfer_copy() {
  local src="$1" dest="$2"
  local base dest_dir
  base=$(basename "$src")
  dest_dir="$dest/$base"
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

  local src_count dest_count
  src_count=$(find "$src" -type f 2>/dev/null | wc -l | tr -d ' ')
  dest_count=$(find "$dest_dir" -type f 2>/dev/null | wc -l | tr -d ' ')
  printf "\n  Source files: %s\n  Dest files:   %s\n" "$src_count" "$dest_count"
  if [ "$dest_count" -lt "$src_count" ]; then
    warn "Destination has fewer files. Check errors above (exFAT name/permission issues are common)."
    log "WARN" "File count mismatch src=$src_count dest=$dest_count"
  else
    success "File count looks good."
  fi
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
    return 1
  fi

  info "Creating tar.gz archive (preserves perms/symlinks/names)..."
  if [ -n "$split_size" ]; then
    info "Splitting into ${split_size} parts"
    tar -C "$(dirname "$src")" -cpf - "$base" | gzip -1 | split -b "$split_size" - "${out}.part-"
    success "Archive parts created:"
    ls -lh "${out}.part-"* | sed 's/^/    /'
    info "Writing SHA-256 checksums..."
    (cd "$dest" && sha256sum "$(basename "$out").part-"* > "$(basename "$out").sha256")
    success "Checksum file: ${out}.sha256"
  else
    tar -C "$(dirname "$src")" -cpf - "$base" | gzip -1 > "$out"
    success "Archive created: $out"
    info "Writing SHA-256 checksum..."
    (cd "$dest" && sha256sum "$(basename "$out")" > "${out}.sha256")
    success "Checksum file: ${out}.sha256"
  fi

  printf "\n  ${BOLD}Verify now / later:${NC}\n"
  if [ -n "$split_size" ]; then
    printf "    cd '%s' && sha256sum -c '%s.sha256'\n" "$dest" "$(basename "$out")"
    printf "    cat '%s.part-'* | gzip -dc | tar -tf - >/dev/null && echo TAR_OK\n" "$(basename "$out")"
  else
    printf "    cd '%s' && sha256sum -c '%s.sha256'\n" "$dest" "$(basename "$out")"
    printf "    tar -tzf '%s' >/dev/null && echo TAR_OK\n" "$(basename "$out")"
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
    return 1
  fi
  local dir
  dir=$(dirname "$sha_file")
  info "Verifying checksums in: $dir"
  (cd "$dir" && sha256sum -c "$(basename "$sha_file")")
  local rc=$?
  if [ $rc -eq 0 ]; then
    success "All checksums OK."
  else
    error "Checksum verification FAILED (exit $rc)."
  fi
  return $rc
}
