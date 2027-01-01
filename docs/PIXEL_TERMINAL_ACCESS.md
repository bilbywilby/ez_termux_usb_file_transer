# Pixel / Android Terminal & File Access (plain-language guide)

This explains why files can feel "missing" between environments, and how to get access safely.

## The short version

Your files may be in **different environments** that do not share the same filesystem:

- **Android files / USB**: mounted by Android (example: `/mnt/media_rw/A6A0-C17C`, `/sdcard`).
- **Termux**: its own Linux home (`$HOME`) plus shared storage only after permission is granted.
- **Droid/Linux VM terminal (Pixel/AVF Debian)**: a separate VM with its own root filesystem (`/home/droid`, `/`). It may **not** see the USB or Android mounts unless they are explicitly shared.

So "I can't see my files" usually means: **you are looking from the wrong environment**, or **permission/sharing is not enabled**.

## 1) Enable Termux storage access (so Termux can see phone files)

In Termux:

```sh
termux-setup-storage
```

Then accept the Android permission prompt. After that, Termux gets:

- `~/storage/shared` -> Android shared storage (`/sdcard`)
- `~/storage/downloads` -> Downloads
- `~/storage/external-1` -> USB/SD (when available)

If `~/storage` is missing, Termux cannot browse Android shared files yet.

## 2) Find the USB mount (Android side)

Run:

```sh
bash ./scripts/find_usb.sh
```

A real example:
```text
MOUNT: /mnt/media_rw/A6A0-C17C
  type: exfat
  access: readable=yes writable=yes
```

If you see "permission denied" when listing `/storage` but `/proc/mounts` shows the mount, trust `/proc/mounts` and use the exact mount path.

## 3) Why Droid VM terminal can't see Termux/Pixel USB files

In the Droid VM (Debian on Android), we saw:

- No USB mount in `/proc/mounts` (no `/mnt/media_rw/*`)
- No `/sdcard`
- VM disks like `/dev/vda`, `/dev/vdc` (local VM storage only)

**Why:** the VM is isolated. Android's USB mount is on the Android host namespace, not inside the VM. This is normal.

### What *did* work (bridge)

The VM had Android shared storage mounted as:

```text
android on /mnt/shared type virtiofs (rw,relatime)
```

So the path was:

```text
Droid VM /mnt/backup  ->  /mnt/shared/Download (virtiofs)  ->  Android /sdcard/Download  ->  USB /mnt/media_rw/<UUID>
```

Commands used:

```sh
# inside Droid VM
cp -av /mnt/backup/droid-home-backup-YYYY-MM-DD/droid-home.tar.gz* /mnt/shared/Download/

# on Android side (AntiGem/Termux)
cp -f /sdcard/Download/droid-home.tar.gz /mnt/media_rw/<UUID>/
sha256sum /mnt/media_rw/<UUID>/droid-home.tar.gz
```

## 4) "Admin mode" / terminal access (safe meaning)

- **Termux:** no root required for normal USB/shared-storage backup. "Admin" usually just means granting the Storage permission.
- **Android shell/AntiGem:** runs as app user. You can read/write what Android allows.
- **Root/adb/shizuku (`su`, `adb shell`, `rish`)**: only use when you intentionally need them and understand the risk. Not required for normal USB file backups.

If a command says "Permission denied" for `/mnt/media_rw` or `/storage`, don't force it with root first. Check the correct mount path and use the shared bridge.

## 5) Quick decision guide

- **Can you see the USB in `--find-usb`?** Use that path as `--dest`.
- **Are you in a VM with no USB?** Check `/mnt/shared`; copy there, then move to USB from Android.
- **No space left on device?** Run `df -h` and clear temp/cache before retrying.
- **Backup finished?** Verify with `sha256sum -c` before deleting originals.
