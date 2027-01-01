# Troubleshooting

Real-world issues encountered while backing up Android/Termux/VM files to a USB flash drive.

See also: [PIXEL_TERMINAL_ACCESS.md](PIXEL_TERMINAL_ACCESS.md) for why files/USB may not be visible across Termux, Android, and the Droid VM terminal.

## 1) "No USB/removable filesystem mount found"

**Symptoms**
- `./ez_usb_transfer.sh --find-usb` shows nothing.
- `/mnt/media_rw/` is missing or not accessible.

**Checks**
```sh
grep -E 'vfat|exfat|ntfs|fuseblk|media_rw' /proc/mounts
ls -la /mnt/media_rw/ 2>/dev/null
ls -la /storage/ 2>/dev/null
```

**Common causes**
- USB drive not plugged in / phone not unlocked.
- Running inside a proot/chroot/VM namespace that does not have USB passthrough.
- Termux storage permission not granted.

**Fixes**
- On Android/Termux: grant storage permission (`termux-setup-storage`) and replug the drive.
- Look for the actual mount in `/proc/mounts` (example: `/dev/block/vold/public:8,65 /mnt/media_rw/A6A0-C17C exfat ...`).
- If inside a VM/proot: use a shared-folder bridge (see [DROID_VM_BRIDGE.md](DROID_VM_BRIDGE.md)).

## 2) USB is mounted, but `cp -a` fails with `Operation not permitted`

**Symptoms**
```
cp: preserving permissions for '...': Operation not permitted
```

**Why**
exFAT (common on flash drives) does not support Unix permissions/xattrs the same way. `cp -a` copies data but may fail when setting metadata.

**Fixes**
- Prefer tar backup (preserves perms/symlinks *inside* the archive):  
  `./scripts/backup_tar.sh --src "$HOME/projects" --dest /mnt/media_rw/<UUID> --split 4096m --gzip-fast`
- For folder copy, use `rsync -rlt` (no perms/owner) or `cp -r`.
- The tool falls back to metadata-free copy when needed.

## 3) "No space left on device"

**Check**
```sh
df -h $HOME /tmp /sdcard
du -sh ${TMPDIR:-/tmp}/* 2>/dev/null | sort -h | tail
```

**Common wins**
- Clear temp: `find ${TMPDIR:-/tmp} -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +` (only if nothing important is running).
- Clear caches (npm/gradle/pip) after confirming they are re-creatable.
- Remove stale `*.swp`, `*.save`, zero-byte leftovers.

**Note:** If the phone's `/data` partition is full, even creating a small script can fail (`cat: write error: No space left on device`).

## 4) Filename problems on exFAT/USB

Some filenames with characters like `:` or quotes may fail on certain Android mount layers.

**Fix**
- Use tar.gz backup (stores names inside archive).
- Or sanitize names during copy (replace `:` with `-`, remove quotes).

## 5) Transfer is slow / huge

For large homes (many GB), folder-copy is slow and error-prone.

**Fix**
- Use split tar.gz with checksum:
```sh
./scripts/backup_tar.sh --src "$HOME" --dest /mnt/media_rw/<UUID> --name home --split 4096m --gzip-fast
```
- Verify:
```sh
cd /mnt/media_rw/<UUID> && sha256sum -c home-backup-YYYY-MM-DD.tar.gz.sha256
```

## 6) "backup_to_usb.sh" got mangled when pasting

If a heredoc paste is interrupted/mixed with prompt text, the script can be corrupted.

**Fix**
```sh
rm -f ~/backup_to_usb.sh ~/.backup_to_usb.sh.swp
# re-paste the full heredoc cleanly
```
Also confirm free space first (`df -h ~`).

## 7) USB mounted on Android but not visible in Droid VM

See [DROID_VM_BRIDGE.md](DROID_VM_BRIDGE.md). This is a namespace issue, not a broken USB.

## 8) "I can't get files across Termux, Droid terminal, and Pixel files"

This is usually expected isolation, not data loss:

- **Termux can't see Android shared files?** Run `termux-setup-storage` and accept the permission prompt.
- **Droid VM can't see USB or /sdcard?** The VM is a separate Linux environment. USB may be mounted on Android only.
- **Fix:** copy from VM to `/mnt/shared/Download/` (virtiofs shared storage), then copy from Android (`/sdcard/Download`) to USB (`/mnt/media_rw/<UUID>`).
- **Termux vs Droid VM homes are different disks/environments.** Use shared storage or a tarball to move files between them.

Quick checks:
```sh
# in Termux
ls ~/storage/shared

# in Droid VM
grep -E 'virtiofs|/mnt/shared|media_rw' /proc/mounts
ls -la /mnt/shared
```
