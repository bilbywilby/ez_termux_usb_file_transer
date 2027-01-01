# ez_termux_usb_file_transer

Simple, safe scripts to back up files from **Termux / Android Linux environments** to a **USB flash drive**.

**Start here:** [START_HERE.md](START_HERE.md) (step-by-step, beginner-friendly)

## What it does

- Finds the real USB mount (often `/mnt/media_rw/<UUID>` on Android).
- Backs up folders with a guided menu or one command.
- Makes verified `tar.gz` backups (recommended for large backups) with SHA-256 checksums.
- Handles common real-world problems:
  - USB not visible in a VM/proot namespace
  - exFAT permission-metadata errors (`cp -a` on exFAT)
  - "No space left on device"
  - slow/large backups (split archives)

## Quick start

```bash
git clone https://github.com/bilbywilby/ez_termux_usb_file_transer.git
cd ez_termux_usb_file_transer
chmod +x ez_usb_transfer.sh scripts/*.sh

# 1) Find USB
bash ./scripts/find_usb.sh

# 2) Check health (space/tools/USB writable)
bash ./ez_usb_transfer.sh --doctor

# 3) Backup (recommended)
bash ./ez_usb_transfer.sh --src "$HOME/projects" --dest auto --tar --split 4096m --dry-run
bash ./ez_usb_transfer.sh --src "$HOME/projects" --dest auto --tar --split 4096m

# 4) Verify
bash ./ez_usb_transfer.sh --verify /mnt/media_rw/<UUID>/projects-backup-YYYY-MM-DD.tar.gz.sha256
```

## Guided menu (CLUI)

```bash
bash ./ez_usb_transfer.sh
```

The menu shows inline hints (detected USB, free space, what to pick next) and safe prompts.

## Commands

| Command | What it does |
|---|---|
| `./scripts/find_usb.sh` | Shows USB mounts from `/proc/mounts` (best first check) |
| `./ez_usb_transfer.sh --find-usb` | Same USB diagnostics inside the main tool |
| `./ez_usb_transfer.sh --doctor` | Checks tools, storage space, USB writable |
| `./ez_usb_transfer.sh --scan` | Shows USB + common source folders |
| `./ez_usb_transfer.sh --src <dir> --dest auto` | Copies a folder to detected USB |
| `./ez_usb_transfer.sh --src <dir> --dest auto --tar --split 4096m` | Verified split tar.gz backup (recommended) |
| `./ez_usb_transfer.sh --verify <file.sha256>` | Verifies backup checksums |
| `./ez_usb_transfer.sh --restore <archive> --to <dir>` | Restores tar.gz / split backup |
| `./ez_usb_transfer.sh --src <file> --bridge /mnt/shared/Download` | Copies backup to VM shared bridge |
| `./scripts/droid_diag.sh` | Read-only diagnostics for VM/proot cases |
| `./scripts/normalize_and_copy.sh` | Strip metadata, copy raw content-only files |
| `./scripts/normalize_and_copy.sh` | Strip metadata, copy raw content-only files |
| `./scripts/shizuku_check.sh` | Checks Shizuku/Shevery/rish availability |

## Real example (this repo's test case)

```text
MOUNT: /mnt/media_rw/A6A0-C17C
  source: /dev/block/vold/public:8,65
  type:   exfat
  access: readable=yes writable=yes
  space:  116G total, 13G used, 103G free (12%)
```

What worked in practice:
- `$HOME` backed up as split `tar.gz` parts + `sha256sum -c` verified.
- `/sdcard` backed up as `tar.gz` + verified.
- A Debian VM (`droid`) couldn't see the USB, so backup was copied via `/mnt/shared` (virtiofs) to Android, then to USB. See [docs/DROID_VM_BRIDGE.md)
- **Why files don't cross Termux/Droid VM/Pixel:** [docs/PIXEL_TERMINAL_ACCESS.md](docs/PIXEL_TERMINAL_ACCESS.md).
- **Shizuku/Shevery route (permission/elevated file access):** [docs/SHIZUKU_SHEVERY_ROUTE.md](docs/SHIZUKU_SHEVERY_ROUTE.md).

## Common problems

- **USB not found:** run `bash ./scripts/find_usb.sh` and see [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)
- **No space left on device:** `df -h` then clear temp/cache
- **exFAT permission errors:** use tar.gz backup (recommended) or rsync `-rlt`
- **VM/proot can't see USB:** use `/mnt/shared` bridge ([docs/DROID_VM_BRIDGE.md](docs/DROID_VM_BRIDGE.md))

## Safety

- No destructive action by default.
- `--dry-run` shows the plan before writing.
- `--delete` requires explicit confirmation.
- Verify before deleting originals: `sha256sum -c` and `tar -tzf`.

## Repo layout

```text
.
├── START_HERE.md               # Simple step-by-step guide
├── ez_usb_transfer.sh          # Interactive + CLI entry point
├── lib/                        # detect/transfer/utils
├── scripts/                    # find_usb, backup_tar, droid_diag, setup, cleanup
├── config/transfer.conf
├── docs/                       # troubleshooting + VM bridge
└── .github/                    # CI + issue template
```

## License

MIT — see [LICENSE](LICENSE).
