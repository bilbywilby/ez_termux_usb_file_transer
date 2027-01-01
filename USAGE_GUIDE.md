# EZ USB Backup - User Guide

## Table of Contents
1. [Quick Start](#quick-start)
2. [Basic Backup Operations](#basic-backup-operations)
3. [Advanced Features](#advanced-features)
4. [Troubleshooting](#troubleshooting)

## Quick Start

### 1. Initialize Termux Storage
```bash
termux-setup-storage
```

### 2. Check Your Environment
```bash
ez_usb_transfer.sh --doctor
```
This checks:
- Required tools (p7zip, sha256sum, etc.)
- Storage space and type
- USB mount status
- Shizuku/Shevery route availability

### 3. Find Your USB Drive
```bash
ez_usb_transfer.sh --find-usb
```
This will show you your USB mount path (e.g., `/mnt/media_rw/A6A0-C17C`).

### 4. Perform a Backup
```bash
ez_usb_transfer.sh --src /path/to/data --dest /mnt/media_rw/A6A0-C17C --yes
```

### 5. Create an Archive (Recommended for Large Backups)
```bash
ez_usb_transfer.sh --src /path/to/data --dest /mnt/media_rw/A6A0-C17C --tar --split 4096m --yes
```
This creates `.tar.gz` archive parts with SHA-256 checksums.

### 6. Restore from Backup
```bash
ez_usb_transfer.sh --restore backup.tar.gz --to /path/to/restore --yes
```

### 7. Check Health & Status
```bash
ez_usb_transfer.sh --doctor
```

## Basic Backup Operations

### Folder Copy Backup
```bash
ez_usb_transfer.sh --src ~/projects --dest /usb/mount --yes
```
- Copies files directly to the USB drive
- Manifest (`manifest.csv`) is created with file status and hashes
- Files are verified after transfer

### Tar Archive Backup
```bash
ez_usb_transfer.sh --src ~/projects --dest /usb/mount --tar --split 4096m --yes
```
- Creates compressed `.tar.gz` archive parts (split at 4GB for exFAT compatibility)
- SHA-256 checksums are generated for each part
- More compatible across different platforms

### Safe Deletion with Versioning
```bash
ez_usb_transfer.sh --src ~/projects --dest /usb/mount --delete --retain 5 --yes
```
- Deletes source files after successful verified copy
- Keeps the last 5 versions of each file if they change
- Version retention policy prevents accidental data loss

## Advanced Features

### Passphrase-Powered Encryption (library API)
`lib/transfer.sh` includes secure passphrase helpers for encrypted stream workflows (no passwords in CLI args):

- `prepare_passphrase_fd3 keyfile /path/to/key` — reads passphrase from a `0600` keyfile on fd 3
- `prepare_passphrase_fd3 env VAR_NAME` — reads passphrase from an environment variable into fd 3
- `prepare_passphrase_fd3 passphrase "..."` — writes passphrase to a temp file and opens on fd 3 (avoid on shared shells)
- `archive_encrypt_stream <src_dir> <out_tmp> [limit_rate]` — encrypts a tar stream via OpenSSL using fd 3

```bash
# Example (library usage in a script)
. ./lib/transfer.sh
chmod 0600 /run/secrets/archive.key
prepare_passphrase_fd3 keyfile /run/secrets/archive.key
archive_encrypt_stream /path/to/data /mnt/usb/archive.tar.enc 10M
```

Notes:
- Pass secrets via keyfile or env var; avoid inline passphrases on shared systems.
- When `limit_rate` is set and `pv` is missing, transfer continues and prints:
  `warning: pv not found; transferring without rate limiting`

### Bandwidth Throttling
Control transfer speed on metered connections:

```bash
ez_usb_transfer.sh --src /path/to/data --dest /mnt/usb --tar --split 4096m --limit-rate 8M --yes
```

- `--limit-rate N` limits speed to N KB/s
- Uses `pv` (Pipe Viewer) for progress monitoring with throttling
- If `pv` is not installed, the transfer continues without rate limiting and emits a single stderr diagnostic: `warning: pv not found; transferring without rate limiting`

## Examples

```sh
# Find USB and run a safe dry-run
./ez_usb_transfer.sh --find-usb
./ez_usb_transfer.sh --src "$HOME/projects" --dest auto --tar --split 4096m --dry-run
```

```sh
# Create a verified backup archive
./ez_usb_transfer.sh --src "$HOME/projects" --dest auto --tar --split 4096m --yes
```

```sh
# Restore from backup
./ez_usb_transfer.sh --restore /mnt/media_rw/XXXX-XXXX/projects-backup-2026-12-31.tar.gz --to "$HOME/restore" --yes
```

## Troubleshooting

### Common Issues

**USB not detected:**
- Run `ez_usb_transfer.sh --find-usb` to see mount paths
- Ensure `termux-setup-storage` has been run
- Try plugging/unplugging the USB drive

**Insufficient space:**
- Check free space with `df -h`
- Use `--split` for large backups (splits at 4GB for exFAT)
- Remove unnecessary files or use a different USB drive

**Permission errors:**
- Run `termux-setup-storage` to grant storage permissions
- For root access: ensure proper Shizuku/Shevery setup

**Verification failures:**
- Run `ez_usb_transfer.sh --verify` to check integrity
- If files fail verification, re-run the backup
- Check for disk errors on the USB drive

### Getting Help
```bash
ez_usb_transfer.sh --help
```
Displays complete usage information.

```bash
ez_usb_transfer.sh --doctor
```
Checks environment and provides diagnostic information.
