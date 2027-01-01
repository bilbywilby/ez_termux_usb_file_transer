# lib/manifest.sh
# ----------------------------------------------------------------------
# Helper for TeraCopy‑style job manifest handling.
# ----------------------------------------------------------------------
# Manifest format (CSV):
#   file_path,status,error_message,src_hash,dest_hash
#   status values: PENDING, COPYING, VERIFIED, FAILED
# ----------------------------------------------------------------------

MANIFEST_FILE="${MANIFEST_FILE:-$HOME/.ez_usb_transfer_manifest.csv}"

# Initialise an empty manifest (overwrites any existing one)
manifest_init() {
    echo "file_path,status,error_message,src_hash,dest_hash" > "${MANIFEST_FILE}"
}

# Add a new entry; called before each file is processed
manifest_add() {
    local path="$1"
    printf '%s,PENDING,,,\n' "${path}" >> "${MANIFEST_FILE}"
}

# Update a row – status and optional error / hashes
#   $1  file_path
#   $2  new_status
#   $3  error_message (optional)
#   $4  src_hash (optional)
#   $5  dest_hash (optional)
manifest_update() {
    local path="$1" new_status="$2" err_msg="${3:-}" src_hash="${4:-}" dest_hash="${5:-}"
    # Use awk to replace the matching line
    awk -F',' -v p="${path}" -v s="${new_status}" -v e="${err_msg}" \
        -v sh="${src_hash}" -v dh="${dest_hash}" '
        BEGIN{OFS=","}
        NR==1{print; next}
        $1==p{
            $2=s; $3=e; $4=sh; $5=dh; print; next
        }
        {print}
    ' "${MANIFEST_FILE}" > "${MANIFEST_FILE}.tmp" && mv "${MANIFEST_FILE}.tmp" "${MANIFEST_FILE}"
}

# Return list of files with status FAILED
manifest_failed_files() {
    awk -F',' '$2=="FAILED"{print $1}' "${MANIFEST_FILE}"
}