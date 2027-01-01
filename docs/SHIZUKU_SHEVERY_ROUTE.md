# Shizuku / Shevery route (Android file access)

Use this route when normal app file access is blocked but you have **Shizuku** running (or Shevery, which provides a Shizuku-compatible service).

## When this helps

- You can see the USB on Android but your shell/app can't read `/mnt/media_rw/<UUID>`.
- You need a file-manager or shell action with elevated Android API access (without root).
- You want to confirm Shizuku is alive before using Shizuku-capable tools.

## What we saw (example)

Shevery diagnostics example (device-side):
- Package: `com.hamondev.shevery` (Shizuku-compatible service)
- TCP mode: enabled (port 34847)
- Binder: alive (`uid=2000`)

This means the Shizuku service was running and available to local clients.

## Safe checks

1. Confirm the USB mount exists (Android side):
   ```sh
   bash ./scripts/find_usb.sh
   ```
2. Confirm Shizuku/Shevery is running (open the Shevery app; status should show running/binder alive).
3. If using a Shizuku shell (rish), only run read/copy commands you understand:
   ```sh
   # example: list USB mount via Shizuku shell (only if rish is configured)
   rish -c 'ls -la /mnt/media_rw'
   ```

## Backup route with Shizuku available

Preferred (no root): keep using this repo's normal backup flow.

1. Find mount: `bash ./scripts/find_usb.sh`
2. Backup: `bash ./scripts/backup_tar.sh --src "$HOME/projects" --dest /mnt/media_rw/<UUID> --split 4096m --gzip-fast`
3. Verify: `bash ./ez_usb_transfer.sh --verify /mnt/media_rw/<UUID>/<backup>.sha256`

If the mount is visible but not writable from your current shell, use a Shizuku-capable file manager to copy the already-created `.tar.gz` / `.sha256` files to the USB.

## VM/proot note

Shizuku does **not** magically expose the Android USB mount inside an isolated Droid VM/proot. For VM cases use the shared-storage bridge:
- VM -> `/mnt/shared/Download` -> Android `/sdcard/Download` -> USB
See [DROID_VM_BRIDGE.md](DROID_VM_BRIDGE.md).

## Safety

- Do not use root/adb/shizuku to delete or overwrite files unless you intended it.
- Verify backups (`sha256sum -c`) before deleting originals.
- Do not paste secrets/tokens into commands.