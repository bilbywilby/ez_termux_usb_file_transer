# EZ USB Backup — Compatibility Matrix

**Supported Android/Termux versions, storage access modes, and tool configurations.**

| Feature | Termux API Level 21+ | Termux API Level 30+ | API 33+ | exFAT | FAT32 | ext4 | SSH/LAN |
|---------|---------------------|---------------------|---------|-------|-------|------|---------|
| **Folder copy** (`--src --dest`) | ✅ Tested | ✅ Tested | ✅ Tested | ✅ Tested | ✅ Tested | ✅ Tested | ⚠️ Limited |
| **Tar archive** (`--tar --split`) | ✅ Tested | ✅ Tested | ✅ Tested | ✅ Tested | ✅ Tested | ✅ Tested | ✅ Tested |
| **Restore from archive** (`--restore`) | ✅ Tested | ✅ Tested | ✅ Tested | ✅ Tested | ✅ Tested | ✅ Tested | ✅ Tested |
| **Manifest tracking** | ✅ Works | ✅ Works | ✅ Works | ✅ Works | ✅ Works | ✅ Works | ✅ Works |
| **SHA-256 verification** | ✅ Works | ✅ Works | ✅ Works | ✅ Works | ✅ Works | ✅ Works | ✅ Works |
| **Preflight --doctor** | ✅ Works | ✅ Works | ✅ Works | ✅ Works | ✅ Works | ✅ Works | ✅ Works |
| **Safe delete (--delete)** | ✅ Versioned | ✅ Versioned | ✅ Versioned | ⚠️ Best-effort | ⚠️ Best-effort | ✅ Reliable | ⚠️ Requires care |
| **USB auto-detection** | ✅ Via `--find-usb` | ✅ Via `--find-usb` | ✅ Via `--find-usb` | ✅ Requires `termux-setup-storage` | ✅ Requires `termux-setup-storage` | N/A | N/A |
| **Shizuku/Shevery** | ✅ Via `rish` | ✅ Via `rish` | ✅ Via `rish` | ⚠️ May need elevated perms | ⚠️ May need elevated perms | ⚠️ May need elevated perms | ✅ Full access |
| **Large files (>4GB)** | ✅ With `--split` | ✅ With `--split` | ✅ With `--split` | ✅ Native exFAT support | ⚠️ FAT32 ≤4GB per file | ✅ Native support | ✅ Native support |

## Key:
- **✅ Tested** — Verified working in this environment
- **⚠️ Best-effort** — Works in many cases, but may have edge-case issues
- **N/A** — Not applicable for this configuration

## Notes:
- **exFAT** requires `termux-setup-storage` and `pkg install exfatprogs` for fsck support
- **FAT32** has 4GB maximum file size limit; use `--tar --split` for larger files
- **SSH/LAN transfers** work with `--src --dest ssh://user@host/path` style paths (experimental)
- **Android 10+** (API 29+) requires `termux-setup-storage` for USB mass storage access
- **Termux API Level 21** (Android 5.0) is the minimum supported version
- **Termux API Level 33** (Android 13) has the most complete feature set

## Unsupported / Known Issues:
- GUI mode (`--gui` or termux-widget) — not implemented for this version
- Automatic password expiry enforcement — policy-only, not technically enforceable
- Cross-platform restore-script generation — special characters may break on non-Linux hosts
