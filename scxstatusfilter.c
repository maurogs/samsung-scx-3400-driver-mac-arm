// scxstatusfilter: CUPS filter wrapper for the Samsung SCX-3400 on macOS.
//
// 1. Runs Samsung's (patched) rastertosec filter with the same arguments.
// 2. Closes stdout so the USB backend can finish sending the job.
// 3. Keeps the job "printing" while it polls the printer's proprietary USB
//    status (vendor control request 0xC1/2, 8 bytes) until the page is
//    really printed. When the printer is out of paper, or in another error, it reports
//    it to CUPS via STATE:/INFO: so macOS shows it in the print queue.
//    The message clears when the problem is fixed.
//
// Status bytes observed on the SCX-3400:
//   idle       81 01 01 ff TT 00 00 00
//   printing   81/89 01 04 ff TT ...
//   no paper   8c 03 02 02 TT ...      (TT = toner %, byte[3] = error code, ff = none)
//   power save 81 aa aa aa TT ...      (same check as Samsung's isPowerSaveMode)
//
// Build: clang -O2 -o scxstatusfilter scxstatusfilter.c -framework IOKit -framework CoreFoundation

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define REAL_FILTER "/Library/Printers/Samsung/UPD/Filters/rastertosec"
#define SAMSUNG_VID 0x04e8

static volatile sig_atomic_t g_cancel = 0;
static const char *g_reason = NULL;   // CUPS state reason currently set by us

static void on_term(int sig) { (void)sig; g_cancel = 1; }

// Serial number from DEVICE_URI (usb://Samsung/SCX-3400%20Series?serial=XXXX), if any.
static void uri_serial(char *out, size_t n) {
    out[0] = 0;
    const char *uri = getenv("DEVICE_URI");
    const char *p = uri ? strstr(uri, "serial=") : NULL;
    if (!p) return;
    p += 7;
    size_t i = 0;
    while (p[i] && p[i] != '&' && i + 1 < n) { out[i] = p[i]; i++; }
    out[i] = 0;
}

static int string_prop_equals(io_service_t svc, CFStringRef key, const char *want) {
    CFStringRef s = IORegistryEntryCreateCFProperty(svc, key, NULL, 0);
    if (!s) return 0;
    char buf[128] = {0};
    CFStringGetCString(s, buf, sizeof buf, kCFStringEncodingUTF8);
    CFRelease(s);
    return strcmp(buf, want) == 0;
}

// Reads the 8 status bytes. Returns 0 on success.
static int read_status(unsigned char st[8]) {
    char serial[128];
    uri_serial(serial, sizeof serial);
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) != KERN_SUCCESS)
        return -1;
    int rc = -1;
    io_service_t svc;
    while (rc != 0 && (svc = IOIteratorNext(it))) {
        int vid = 0;
        CFNumberRef num = IORegistryEntryCreateCFProperty(svc, CFSTR("idVendor"), NULL, 0);
        if (num) { CFNumberGetValue(num, kCFNumberIntType, &vid); CFRelease(num); }
        if (vid != SAMSUNG_VID || (serial[0] && !string_prop_equals(svc, CFSTR("USB Serial Number"), serial))) {
            IOObjectRelease(svc);
            continue;
        }
        IOCFPlugInInterface **plug = NULL;
        SInt32 score;
        kern_return_t kr = IOCreatePlugInInterfaceForService(svc, kIOUSBDeviceUserClientTypeID,
                                                             kIOCFPlugInInterfaceID, &plug, &score);
        IOObjectRelease(svc);
        if (kr != KERN_SUCCESS || !plug) continue;
        IOUSBDeviceInterface **dev = NULL;
        (*plug)->QueryInterface(plug, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID), (LPVOID *)&dev);
        (*plug)->Release(plug);
        if (!dev) continue;
        memset(st, 0, 8);
        IOUSBDevRequestTO req = {.bmRequestType = 0xC1, .bRequest = 2, .wValue = 0, .wIndex = 0,
                                 .wLength = 8, .pData = st, .noDataTimeout = 3000, .completionTimeout = 3000};
        if ((*dev)->DeviceRequestTO(dev, &req) == kIOReturnSuccess && req.wLenDone >= 4) rc = 0;
        (*dev)->Release(dev);
    }
    IOObjectRelease(it);
    return rc;
}

static void set_reason(const char *reason, const char *msg) {
    if (g_reason && (!reason || strcmp(g_reason, reason) != 0)) {
        fprintf(stderr, "STATE: -%s\n", g_reason);
        g_reason = NULL;
    }
    if (reason && !g_reason) {
        fprintf(stderr, "STATE: +%s\n", reason);
        g_reason = reason;
    }
    if (msg) fprintf(stderr, "INFO: %s\n", msg);
    fflush(stderr);
}

static void monitor(void) {
    time_t start = time(NULL), last_ok = start;
    int busy_seen = 0, idle_streak = 0, err_shown = 0;
    unsigned char st[8];

    while (!g_cancel) {
        time_t now = time(NULL);
        if (read_status(st) != 0) {
            if (now - last_ok > 30) {
                fprintf(stderr, "DEBUG: scxstatusfilter: cannot read printer status, giving up\n");
                break;
            }
        } else {
            last_ok = now;
            int code = st[3];
            int sleeping = st[1] == 0xaa && st[2] == 0xaa && st[3] == 0xaa;  // power save
            int error = !sleeping && code != 0xff;
            int busy = !sleeping && ((st[0] & 0x08) || st[2] == 0x04);
            int idle = sleeping || (!error && !busy && st[2] == 0x01);
            fprintf(stderr, "DEBUG: scxstatusfilter: %02x %02x %02x %02x toner=%d%%\n",
                    st[0], st[1], st[2], st[3], st[4]);

            if (error) {
                busy_seen = 1;
                idle_streak = 0;
                if (code == 0x02)
                    set_reason("media-empty-error",
                               err_shown ? NULL : "Out of paper: load paper and press the Stop/Clear (X) button on the printer.");
                else {
                    char m[160];
                    snprintf(m, sizeof m, "Printer error (code %02x): check the printer and press the Stop/Clear (X) button.", code);
                    set_reason("other-error", err_shown ? NULL : m);
                }
                err_shown = 1;
            } else {
                if (g_reason) { set_reason(NULL, "Printing..."); err_shown = 0; }
                if (busy) { busy_seen = 1; idle_streak = 0; }
                if (idle) idle_streak++;
                // Done: idle twice in a row after the job ran, or never got busy within 20 s.
                if (idle_streak >= 2 && (busy_seen || now - start >= 20)) break;
            }
        }
        // While in error, wait as long as needed (up to 12 h); otherwise 10 min max.
        if (now - start > (g_reason ? 12 * 3600 : 600)) break;
        sleep(1);
    }
    set_reason(NULL, NULL);
}

int main(int argc, char *argv[]) {
    signal(SIGTERM, on_term);
    signal(SIGPIPE, SIG_IGN);

    pid_t pid = fork();
    if (pid < 0) { perror("ERROR: fork"); return 1; }
    if (pid == 0) {
        signal(SIGTERM, SIG_DFL);
        argv[0] = REAL_FILTER;
        execv(REAL_FILTER, argv);
        perror("ERROR: exec rastertosec");
        _exit(1);
    }
    // The child has our stdout; drop ours so the backend sees EOF when the child exits.
    close(STDOUT_FILENO);

    int status = 0;
    while (waitpid(pid, &status, 0) < 0) {
        if (g_cancel) { kill(pid, SIGTERM); g_cancel = 0; }
    }
    if (!WIFEXITED(status) || WEXITSTATUS(status) != 0)
        return WIFEXITED(status) ? WEXITSTATUS(status) : 1;

    (void)argc;
    monitor();
    return 0;
}
