# Samsung SCX-3400 on Apple Silicon Macs (M1/M2/M3…): printing and scanning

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

## Out-of-paper (and other) alerts

Out of the box, macOS never shows an error when the printer runs out of paper. The SCX-3400 takes the whole page into its
memory in a couple of seconds, so CUPS marks the job as completed while the printer sits there with its red status light on.
Standard PJL `INFO STATUS` only returns a generic `CODE=50000`.

`scxstatusfilter` is a small wrapper filter that the PPD calls in place of `rastertosec`. It runs the patched Samsung filter,
then keeps the job open and polls the printer's proprietary USB status (vendor control request `0xC1`/`2`, 8 bytes; the same
request Samsung's `commandtosec` uses) until the page has actually printed. If the printer runs out of paper, it sets the
standard `media-empty-error` reason. macOS then shows *"Out of paper: load paper and press the Stop/Clear (X) button"*
in the print queue, and the message clears when you fix the problem.

Status bytes seen on the SCX-3400 (`TT` = toner %):

| State | Bytes |
|---|---|
| Idle | `81 01 01 ff TT 00 00 00` |
| Printing | `81/89 01 04 ff TT …` |
| Out of paper | `8c 03 02 02 TT …` |
| Power save | `81 aa aa aa TT …` |

Byte 3 is the error code (`ff` = none). Any error code other than `02` shows up as a generic printer error that includes the code.
`tools/scxstatus.c` prints the raw status, which helps when mapping more codes (for example, cover open or jam).
This repository **does not contain any Samsung binaries**: the patch is applied to the driver already installed on your Mac.

## Scanner

Samsung's scan driver doesn't work on Apple Silicon. The scanner is supported natively (arm64) by
[SANE](http://www.sane-project.org/)'s `xerox_mfp` backend, but macOS apps can't use SANE directly.
`install-scanner.sh` builds [AirSane](https://github.com/SimulPiscator/AirSane) and installs it as a system service.
AirSane publishes the scanner over Apple's AirScan (eSCL) protocol, so it works in the native macOS scanning UI
without any extra app.

```bash
bash install-scanner.sh      # as your normal user, not sudo; asks for your password at the end
```

Then go to **System Settings → Printers & Scanners → Add Printer, Scanner or Fax…** and add
**"Samsung SCX-3400 Series"** of kind **Bonjour Scanner**. (The USB printer entry only shows the printer.)
After that, the scanner works from Printers & Scanners, Image Capture and Preview (*File → Import from Scanner*).
If macOS asks whether `airsaned` may accept incoming network connections, click **Allow**. By default AirSane only accepts
connections from local addresses.

The installer needs Homebrew and the Xcode Command Line Tools, and it installs `sane-backends`. It also builds AirSane
v0.4.16 from source. AirSane's macOS defaults include the gamma correction macOS expects. Status page: <http://localhost:8090/>.
To remove it: `sudo bash uninstall-scanner.sh`.

## Requirements

- Samsung UPD **3.93** installed (`/Library/Printers/Samsung/UPD/Version.plist` → `3.93.00`)
- Rosetta 2 (`softwareupdate --install-rosetta`)
- Xcode Command Line Tools (`xcode-select --install`) to build the status filter
- The printer added in System Settings → Printers & Scanners with the "Samsung SCX-3400 Series" driver

## Install

```bash
sudo bash install.sh
```

If you have no TTY, or the repo lives in Desktop/Documents (folders protected by TCC), copy it somewhere else first:

```bash
S=/private/tmp/scx && mkdir -p $S && cp install.sh patch_rastertosec.py scxstatusfilter.c $S/ && \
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
| `install.sh` | Backs up the originals, patches the filter, builds and installs the status filter, fixes the PPDs and restarts CUPS |
| `uninstall.sh` | Restores the original files |
| `patch_rastertosec.py` | The patcher: `patch_rastertosec.py <original_rastertosec> <output>` |
| `scxstatusfilter.c` | Wrapper filter that reports out-of-paper and other printer errors to macOS |
| `tools/scxstatus.c` | Diagnostic tool that prints the raw 8-byte USB status |
| `install-scanner.sh` | Installs SANE and builds and installs AirSane as a service, so the scanner works natively in macOS |
| `uninstall-scanner.sh` | Removes the AirSane service |

Tested on a MacBook Air M1 running macOS 15 (Darwin 24.6) with an SCX-3400 over USB: printing (including from Preview), out-of-paper alerts, and scanning from Image Capture, including after the printer is switched off and on again.
Other models that use `rastertosec` with `DoPageProcessCMS` (those with `eCMSMode: "1"` in their PPD) may have the same problem. Only the SCX-3400 has been tested.
