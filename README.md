# ez_termux_usb_file_transer

Practical scripts for backing up files from **Termux / Android Linux environments** to a **USB flash drive** (OTG), with real-world handling for exFAT mounts, missing USB namespaces (proot/VM), and "phone is full" recovery.

This repo was refactored from a monolithic README into working files and updated to reflect an actual backup session on Android (AntiGem/Termux-style shell + a Debian VM "droid" terminal).

## What this solves

- Find the real USB mount when `/storage` is confusing or permission-denied.
- Back up folders to USB as a **verified `tar.gz`** (recommended for large backups).
- Handle **exFAT** quirks (`cp -a` metadata errors, filename issues).
- Bridge backups when the USB is mounted on Android but **not visible inside a VM/proot** (use `/mnt/shared` virtiofs shared storage).
- Diagnose "No space left on device" before the copy fails.

## Real case (from this session)

| Item | Value |
|---|---|
| USB drive | Lexar USB Flash Drive (exFAT) |
| Android mount | `/mnt/media_rw/A6A0-C17C` (`/dev/block/vold/public:8,65`) |
| Backup target | `/data/user/0/ai.antigem/files/home/projects` (folder copy) + full `$HOME` / `/sdcard` as split `tar.gz` |
| Full `$HOME` archive | 10.4 GB in 3 split parts (`4G` each) + SHA-256 manifest |
| `/sdcard` archive | 430 MB + SHA-256 manifest |
| VM case | Debian VM (`droid`) could not see USB; used `/mnt/shared` (virtiofs) to copy `droid-home.tar.gz` to Android, then to USB |
| Verification | `sha256sum -c` OK and `tar -tzf` OK |

## Quick start

```bash
git clone https://github.com/bilbywilby/ez_termux_usb_file_transer.git
cd ez_termux_usb_file_transer
chmod +x ez_usb_transfer.sh scripts/*.sh

# 1) Find the USB mount
./scripts/find_usb.sh
# or
./ez_usb_transfer.sh --find-usb

# 2) Check environment (space/tools/USB writable)
./ez_usb_transfer.sh --doctor

# 3) Back up a directory (recommended: verified tar.gz)
./scripts/backup_tar.sh --src "$HOME/projects" --dest /mnt/media_rw/<UUID> --split 4096m --gzip-fast

# 4) Verify
cd /mnt/media_rw/<UUID>
sha256sum -c projects-backup-YYYY-MM-DD.tar.gz.sha256
# or
./ez_usb_transfer.sh --verify /mnt/media_rw/<UUID>/projects-backup-YYYY-MM-DD.tar.gz.sha256
```

## Repo layout

```text
.
├── ez_usb_transfer.sh          # Interactive + CLI entry point
├── lib/
│   ├── utils.sh                # Colors/logging/helpers
│   ├── detect.sh               # /proc/mounts USB detection
│   └── transfer.sh             # Copy + tar.gz backup logic
├── scripts/
│   ├── setup.sh                # Termux dependency/permission setup
│   ├── find_usb.sh             # Standalone USB mount finder
│   ├── backup_tar.sh           # Standalone verified tar.gz backup
│   ├── droid_diag.sh           # Read-only diagnostics for VM/proot cases
│   └── cleanup.sh              # Remove staged leftovers (explicit confirm)
├── config/
│   └── transfer.conf           # Defaults
├── docs/
│   ├── TROUBLESHOOTING.md      # Real fixes (exFAT, no-space, namespace)
│   └── DROID_VM_BRIDGE.md      # VM -> /mnt/shared -> Android -> USB bridge
├── .github/workflows/shellcheck.yml
├── CONTRIBUTING.md
├── LICENSE
└── README.md
```

## Recommended backup commands

### Guided interactive mode (CLUI)

```sh
./ez_usb_transfer.sh
```

The menu shows inline hints (detected USB, free space, recommended next step) and prompts for missing info.

### Folder backup (small/medium)

```sh
./ez_usb_transfer.sh --src "$HOME/projects" --dest auto
```

### Large/full backup (recommended, with dry-run)

```sh
# preview first (no writes)
./ez_usb_transfer.sh --src "$HOME" --dest auto --tar --split 4096m --dry-run
```

Use split `tar.gz` + SHA-256 (preserves permissions/symlinks/names; safer than raw exFAT copy):

```sh
# $HOME
./scripts/backup_tar.sh --src "$HOME" --dest /mnt/media_rw/<UUID> --name home --split 4096m --gzip-fast

# shared /sdcard
./scripts/backup_tar.sh --src /sdcard --dest /mnt/media_rw/<UUID> --name sdcard --split 4096m --gzip-fast
```

Verify:
```sh
cd /mnt/media_rw/<UUID>
sha256sum -c home-backup-YYYY-MM-DD.tar.gz.sha256
sha256sum -c sdcard-backup-YYYY-MM-DD.tar.gz.sha256
```

Restore:
```sh
# home archive
cat home-backup-YYYY-MM-DD.tar.gz.part-* | gzip -dc | tar -C /data/user/0/ai.antigem/files -xpf -

# sdcard archive
cat sdcard-backup-YYYY-MM-DD.tar.gz.part-* | gzip -dc | tar -C / -xpf -
```

## Find the USB mount

```sh
./scripts/find_usb.sh
```

What to look for (real example):
```text
MOUNT: /mnt/media_rw/A6A0-C17C
  source: /dev/block/vold/public:8,65
  type:   exfat
  access: readable=yes writable=yes
  space:  116G total, 13G used, 103G free (12%)
```

## exFAT notes (important)

- `cp -a` may print `Operation not permitted` when setting metadata on exFAT. Data can still copy, but verification is required.
- Prefer **tar.gz archives** for reliable backups (permissions/symlinks stored inside archive).
- Some filenames (`:` / quotes) can be problematic on Android exFAT mounts; tar preserves them, folder-copy may need sanitizing.

## VM / proot case (USB not visible)

If you're in a Debian/Android VM or proot and USB isn't mounted inside that namespace:

1. Run diagnostics:
   ```sh
   ./scripts/droid_diag.sh
   ```
2. Check for a shared bridge:
   ```sh
   grep -E '9p|virtiofs|fuse|sshfs|cifs|/mnt/shared' /proc/mounts
   ls -la /mnt/shared
   ```
3. Copy backup to `/mnt/shared/Download/` (Android-visible), then copy to USB from Android side.

Full walkthrough: [docs/DROID_VM_BRIDGE.md](docs/DROID_VM_BRIDGE.md)

## "No space left on device"

```sh
df -h ~ /tmp /sdcard
du -sh ${TMPDIR:-/tmp}/* 2>/dev/null | sort -h | tail
```

Common quick win: clear temp files (only when safe):
```sh
find "${TMPDIR:-/tmp}" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
```

See [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

## Safety

- No destructive action by default.
- `--delete` / move mode requires explicit confirmation.
- Verify backups (`sha256sum -c`, `tar -tzf`) before deleting originals.
- Do **not** reset/wipe a VM or home directory until backups are verified in at least two locations.

## License

MIT — see [LICENSE](LICENSE).
