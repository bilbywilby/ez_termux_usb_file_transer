# Droid VM / proot USB bridge

This documents a real case: an Android "Linux terminal" (Debian VM / AVF, user `droid`) where the USB flash drive was **not** visible inside the VM, but was mounted on the Android host.

## The symptom

Inside the VM:
```sh
ls /mnt/media_rw/        # empty / not present
grep -E 'vfat|exfat|ntfs|fuseblk|media_rw' /proc/mounts  # no USB
ls /sdcard               # missing
```

On the Android side (AntiGem/Termux context), `/proc/mounts` showed:
```text
/dev/block/vold/public:8,65 /mnt/media_rw/A6A0-C17C exfat rw,...
```

So the USB (Lexar, exFAT) was mounted on Android, but not passed into the VM namespace.

## The bridge that worked

The VM exposed Android shared storage via virtiofs:
```text
android on /mnt/shared type virtiofs (rw,relatime)
```

`/mnt/shared` contained the normal Android shared folders (`Download`, `Pictures`, `DCIM`, ...).

### Steps

1. **Create a verified backup inside the VM** (local disk had space):
```sh
DEST="/mnt/backup/droid-home-backup-$(date +%Y-%m-%d)"
mkdir -p "$DEST"
tar --ignore-failed-read -cpf - -C /home droid | gzip -1 > "$DEST/droid-home.tar.gz"
sha256sum "$DEST/droid-home.tar.gz" > "$DEST/droid-home.tar.gz.sha256"
ls -lh "$DEST"
```

2. **Copy the backup to shared storage (VM -> Android-visible):**
```sh
cp -av /mnt/backup/droid-home-backup-YYYY-MM-DD/droid-home.tar.gz* /mnt/shared/Download/
```

3. **From Android/AntiGem, copy to USB and verify:**
```sh
cp -f /sdcard/Download/droid-home.tar.gz /mnt/media_rw/A6A0-C17C/
sha256sum /mnt/media_rw/A6A0-C17C/droid-home.tar.gz
tar -tzf /mnt/media_rw/A6A0-C17C/droid-home.tar.gz >/dev/null && echo TAR_OK
```

## What to check first

Inside the VM:
```sh
grep -E '9p|virtiofs|fuse|sshfs|cifs|/mnt/shared' /proc/mounts
ls -la /mnt/shared 2>/dev/null
```

If `/mnt/shared` (or another shared mount) exists, use it as the bridge. If not, use network transfer (`python3 -m http.server`) or the platform's VM file-sharing feature.

## Safety note

Do not "reset the VM to new" until backups are verified on at least two locations (e.g. VM backup disk + USB, or USB + AntiGem). Verify with both SHA-256 and `tar -tzf`/`gzip -t`.
