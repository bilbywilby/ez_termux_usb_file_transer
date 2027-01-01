# Contributing

Small, practical improvements are welcome.

## Guidelines

- Keep scripts **POSIX/Bash compatible** where possible (this repo targets Termux/Android shells).
- Do not add destructive defaults. Any delete/wipe action must require explicit confirmation.
- Prefer safe, verifiable backup flows (`tar.gz` + SHA-256).
- Test on real Android/Termux constraints when possible (exFAT mounts, limited permissions, no `/tmp` assumptions).

## Checks

```sh
bash -n ez_usb_transfer.sh lib/*.sh scripts/*.sh
shellcheck ez_usb_transfer.sh lib/*.sh scripts/*.sh   # if installed
```

## Reporting issues

Include:
- device/Android version
- environment (Termux, proot, VM/AVF, AntiGem)
- `./scripts/find_usb.sh` output
- `df -h` and relevant `/proc/mounts` line (redact serials if needed)
