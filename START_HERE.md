# START HERE

Use this if you just want to back up files from Termux/Android to a USB flash drive safely.

## 1) Plug in the USB drive
- Plug the USB drive in (OTG).
- Unlock your phone.
- If Android asks for permission, allow it.

**If you use Termux:** run `termux-setup-storage` once and accept the Android permission prompt (this lets Termux see shared storage).

**If you use the Pixel/Linux VM terminal (Droid):** the USB may not appear inside the VM. That's normal — see `docs/PIXEL_TERMINAL_ACCESS.md`.

## 2) Open Termux / your shell and go to this repo

```sh
cd ez_termux_usb_file_transer
chmod +x ez_usb_transfer.sh scripts/*.sh
```

## 3) Find the USB (first thing to check)

```sh
bash ./scripts/find_usb.sh

# Optional: normalize + copy raw content (strips perms/xattr)
bash ./scripts/normalize_and_copy.sh --src "$HOME/projects" --dest /mnt/media_rw/<UUID> [--dry-run]
# or
bash ./ez_usb_transfer.sh --find-usb
```

You want to see a mount like:
`/mnt/media_rw/A6A0-C17C` (type `exfat`, readable=yes writable=yes)

## 4) Check your device

```sh
bash ./ez_usb_transfer.sh --doctor
```

This shows free space, tools, and whether the USB is writable.

## 5) Back up (recommended: tar.gz + checksum)

Small/medium folder:
```sh
bash ./ez_usb_transfer.sh --src "$HOME/projects" --dest auto
```

Large/full backup (recommended):
```sh
bash ./ez_usb_transfer.sh --src "$HOME" --dest /mnt/media_rw/<UUID> --tar --split 4096m --dry-run
# remove --dry-run when the plan looks right
bash ./ez_usb_transfer.sh --src "$HOME" --dest /mnt/media_rw/<UUID> --tar --split 4096m
```

## 6) Verify the backup (do this)

```sh
cd /mnt/media_rw/<UUID>
sha256sum -c <your-backup>.sha256
```

Or:
```sh
bash ./ez_usb_transfer.sh --verify /mnt/media_rw/<UUID>/<your-backup>.sha256
```

## If something goes wrong

- USB not found: `docs/TROUBLESHOOTING.md`
- Need Shizuku/Shevery route: `docs/SHIZUKU_SHEVERY_ROUTE.md`
- Using a Debian VM/proot and USB is not visible: `docs/DROID_VM_BRIDGE.md`
- "No space left on device": run `df -h` and clear temp/cache before retrying

## Safety

- Do not delete originals until the backup is verified.
- Use `--dry-run` first for big backups.
- `--delete` is dangerous and asks for explicit confirmation.