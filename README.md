# Samsung SCX-3400 on Apple Silicon Macs (M1/M2/M3…)

A fix for the **Samsung SCX-3400** connected over USB to an Apple Silicon Mac.
The printer is detected, but when you print nothing happens and the queue shows **"Filter failed"**.
The same driver works on Intel Macs.

## Root cause

The official *Samsung Universal Print Driver 3.93* has two bugs:

1. **Wrong path in the PPD.** `eCMSLibFile` points to
   `/Library/Printers/Samsung/UPD/Filters/SCMS/libscmssc.dylib`, but the installer puts the library in
   `/Library/Printers/Samsung/UPD/SCMS/`. The `dlopen` fails and the `rastertosec` filter exits with status 1 without printing any message.
2. **Missing argument in `rastertosec`.** `DoPageProcessCMS()` calls `GeneratePJL()` without its
   6th argument (`copies`, i.e. `argv[4]`), so `GeneratePJL` uses whatever is in register `r9`. On Intel that
   happened to be a valid pointer. Under Rosetta 2 it is `NULL`, and the filter crashes in `atoi(NULL)`.
   (`DoPageProcessCMS3()` passes the argument correctly.)

## The fix

- The SCMS library path is corrected in the CUPS queue PPD and in the driver's source PPD.
- `rastertosec` is patched (x86_64 slice; it runs under Rosetta). The call to `GeneratePJL` is redirected to a
  9-byte trampoline placed in unused alignment padding: `mov r9, [rbp+0x10] ; jmp GeneratePJL`. The binary is then re-signed
  with an ad-hoc signature.

The patcher checks the original bytes before changing anything and aborts if your driver version doesn't match.
This repository **does not contain any Samsung binaries**: the patch is applied to the driver already installed on your Mac.

## Requirements

- Samsung UPD **3.93** installed (`/Library/Printers/Samsung/UPD/Version.plist` → `3.93.00`)
- Rosetta 2 (`softwareupdate --install-rosetta`)
- The printer added in System Settings → Printers & Scanners with the "Samsung SCX-3400 Series" driver

## Install

```bash
sudo bash install.sh
```

If you have no TTY, or the repo lives in Desktop/Documents (folders protected by TCC), copy it somewhere else first:

```bash
S=/private/tmp/scx && mkdir -p $S && cp install.sh patch_rastertosec.py $S/ && \
osascript -e "do shell script \"bash $S/install.sh\" with administrator privileges"
```

Backups of the original files go to `/Library/Printers/Samsung/UPD/backup-scx3400-fix`.
If you reinstall or update the Samsung driver, run `install.sh` again.

## Uninstall

```bash
sudo bash uninstall.sh
```

## Files

| File | What it does |
|---|---|
| `install.sh` | Backs up the originals, patches the filter, fixes the PPDs and restarts CUPS |
| `uninstall.sh` | Restores the original files |
| `patch_rastertosec.py` | The patcher: `patch_rastertosec.py <original_rastertosec> <output>` |

Tested on a MacBook Air M1 running macOS 15 (Darwin 24.6) with an SCX-3400 over USB.
Other models that use `rastertosec` with `DoPageProcessCMS` (those with `eCMSMode: "1"` in their PPD) may have the same problem. Only the SCX-3400 has been tested.
