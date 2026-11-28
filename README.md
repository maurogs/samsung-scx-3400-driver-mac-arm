# Samsung SCX-3400 on Apple Silicon Macs (M1/M2/M3…): printing and scanning

Makes the **Samsung SCX-3400** work over USB on Apple Silicon Macs.
Without this fix, the printer is detected, but printing does nothing and the queue shows **"Filter failed"**. The same driver works on Intel Macs.
The scanner doesn't work at all.

With this installed:

- ✅ Printing works (from any app, including Preview).
- ✅ macOS shows **"Out of paper"** and other printer errors.
- ✅ The scanner works natively in **Printers & Scanners**, **Image Capture** and **Preview**, with no extra app.

## Quick install (.pkg)

1. Install the **Samsung Universal Print Driver 3.93** for macOS from HP's support site. This repository doesn't
   redistribute Samsung's software.
2. Make sure **Rosetta 2** is installed (`softwareupdate --install-rosetta`). Samsung's driver is Intel-only.
3. Download `SCX-3400-macOS-arm-<version>.pkg` from **[Releases](https://github.com/maurogs/samsung-scx-3400-driver-mac-arm/releases)** and open it.
   The *Customize* button lets you install only the printing fix or only the scanner.

   > ⚠️ **The package is unsigned.** It isn't signed with an Apple Developer ID, so the first time you open it macOS blocks it
   > ("Apple could not verify…"). You only need to allow it once:
   > 1. Open the .pkg. When macOS blocks it, click **Done** (or **OK**).
   > 2. Go to **System Settings → Privacy & Security** and scroll down to the *Security* section.
   > 3. Next to the message about `SCX-3400-macOS-arm-….pkg`, click **Open Anyway**, then confirm with your password or Touch ID.
   > 4. The installer opens normally.
   >
   > If you prefer not to run an unsigned package, use the [alternative installation with the .sh scripts](#alternative-install-with-the-sh-scripts).
4. Add the devices in **System Settings → Printers & Scanners → Add Printer, Scanner or Fax…**:
   - the USB printer **"Samsung SCX-3400 Series"** (driver: *Samsung SCX-3400 Series*), if it isn't there yet;
   - **"Samsung SCX-3400 Series"** of kind **Bonjour Scanner**, for scanning.
   If macOS asks whether `airsaned` may accept incoming network connections, click **Allow**.

If the printer runs out of paper, load paper and press the printer's **Stop/Clear (X)** button to resume.

If you reinstall or update the Samsung driver, run the .pkg again.

**Uninstall:**

```bash
sudo /bin/bash /Library/Printers/Samsung/UPD/SCX3400Fix/uninstall-printer-fix.sh   # printing fix
sudo /bin/bash /usr/local/share/scx3400-airsane/uninstall-scanner.sh              # scanner
```

## How it works

### Printing: two bugs in Samsung's driver

The official *Samsung Universal Print Driver 3.93* has two bugs that only show up on Apple Silicon:

1. **Wrong path in the PPD.** `eCMSLibFile` points to
   `/Library/Printers/Samsung/UPD/Filters/SCMS/libscmssc.dylib`, but the installer puts the library in
   `/Library/Printers/Samsung/UPD/SCMS/`. The `dlopen` fails and the `rastertosec` filter exits with status 1 without printing any message.
2. **Missing argument in `rastertosec`.** `DoPageProcessCMS()` calls `GeneratePJL()` without its
   6th argument (`copies`, i.e. `argv[4]`), so `GeneratePJL` uses whatever is in register `r9`. On Intel that
   happened to be a valid pointer. Under Rosetta 2 it is `NULL`, and the filter crashes in `atoi(NULL)`.
   (`DoPageProcessCMS3()` passes the argument correctly.)

The fix corrects the path in the PPDs and patches `rastertosec` (`scxpatch.c`). In the x86_64 slice, the call to `GeneratePJL` is
redirected to a 9-byte trampoline placed in unused alignment padding: `mov r9, [rbp+0x10] ; jmp GeneratePJL`. The binary is then re-signed
with an ad-hoc signature. The patcher checks the original bytes before changing anything and refuses to touch any other driver version.
This repository **doesn't contain any Samsung binaries**: the patch is applied to the driver already installed on your Mac.
Backups of the original files go to `/Library/Printers/Samsung/UPD/backup-scx3400-fix`.

### Out-of-paper (and other) alerts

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

### Scanner

Samsung's scan driver doesn't work on Apple Silicon. The scanner is supported natively by
[SANE](http://www.sane-project.org/)'s `xerox_mfp` backend, and [AirSane](https://github.com/SimulPiscator/AirSane)
publishes it over Apple's AirScan (eSCL) protocol. AirSane runs as a LaunchDaemon (`org.simulpiscator.airsaned`), so the
scanner works in the native macOS scanning UI. The .pkg ships one self-contained `airsaned`, statically linked with
SANE 1.4.0 (`xerox_mfp` backend only), libusb, libjpeg and libpng, so it doesn't need Homebrew. It picks the scanner up automatically when you plug
it in or switch it on. By default it only accepts connections from local addresses. Status page: <http://localhost:8090/>.

## Alternative: install with the .sh scripts

This does the same as the .pkg, but builds everything on your Mac from the source in this repo. That way nothing unsigned is downloaded.

**Requirements:** the Samsung Universal Print Driver 3.93 and Rosetta 2 (as above), the Xcode Command Line Tools
(`xcode-select --install`), and [Homebrew](https://brew.sh) for the scanner part.

```bash
git clone https://github.com/maurogs/samsung-scx-3400-driver-mac-arm.git
cd samsung-scx-3400-driver-mac-arm

sudo /bin/bash install.sh             # printing fix + out-of-paper alerts
/bin/bash install-scanner.sh          # scanner: run as your normal user (not sudo); it asks for your password at the end
```

Then add the printer and the **Bonjour Scanner** in Printers & Scanners, as in step 4 of the quick install.
Use `/bin/bash` explicitly in case `bash` is aliased in your shell.

If the repo lives in Desktop/Documents (folders protected by TCC) or you have no TTY, copy the files somewhere else first:

```bash
S=/private/tmp/scx && mkdir -p $S && cp install.sh scxpatch.c scxstatusfilter.c $S/ && \
osascript -e "do shell script \"/bin/bash $S/install.sh\" with administrator privileges"
```

Uninstall with `sudo /bin/bash uninstall.sh` and `sudo /bin/bash uninstall-scanner.sh`.

### Building the .pkg

```bash
brew install cmake libusb jpeg-turbo libpng
/bin/bash packaging/build-pkg.sh 1.0.0     # → dist/SCX-3400-macOS-arm-1.0.0.pkg
```

## Files

| File | What it does |
|---|---|
| `scxpatch.c` | Patches Samsung's `rastertosec`: `scxpatch <original> <output>` |
| `scxstatusfilter.c` | Wrapper filter that reports out-of-paper and other printer errors to macOS |
| `install.sh` / `uninstall.sh` | Install or undo the printing fix from source |
| `install-scanner.sh` / `uninstall-scanner.sh` | Install or remove the scanner service from source (Homebrew SANE + AirSane) |
| `packaging/` | `.pkg` build script, installer scripts, LaunchDaemon and installer pages |
| `tools/scxstatus.c` | Diagnostic tool that prints the raw 8-byte USB status |

## Compatibility

Tested on a MacBook Air M1 running macOS 15 (Darwin 24.6) with an SCX-3400 over USB. The tests covered printing
(including from Preview), out-of-paper alerts, and scanning from Image Capture, including after the printer is switched off and on
or unplugged and plugged back in. The .pkg declares macOS 13 or later, but only macOS 15 has been tested.
Other models that use `rastertosec` with `DoPageProcessCMS` (those with `eCMSMode: "1"` in their PPD) may have the same
printing problem. Only the SCX-3400 has been tested.

Unofficial project, not affiliated with Samsung or HP.
