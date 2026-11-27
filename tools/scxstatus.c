// scxstatus: prints the proprietary USB status of a Samsung printer
// (vendor control request bmRequestType=0xC1, bRequest=2, 8 bytes),
// the same request Samsung UPD's commandtosec uses. Diagnostic tool.
// Build: clang -o scxstatus scxstatus.c -framework IOKit -framework CoreFoundation
#include <stdio.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/usb/IOUSBLib.h>

int main(void) {
    CFMutableDictionaryRef match = IOServiceMatching("IOUSBHostDevice");
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, match, &it) != KERN_SUCCESS) return 2;
    io_service_t svc;
    int found = 0;
    while ((svc = IOIteratorNext(it))) {
        int vid = 0;
        CFNumberRef n = IORegistryEntryCreateCFProperty(svc, CFSTR("idVendor"), NULL, 0);
        if (n) { CFNumberGetValue(n, kCFNumberIntType, &vid); CFRelease(n); }
        if (vid != 0x04e8) { IOObjectRelease(svc); continue; }  // Samsung
        IOCFPlugInInterface **plug; SInt32 score;
        if (IOCreatePlugInInterfaceForService(svc, kIOUSBDeviceUserClientTypeID,
                kIOCFPlugInInterfaceID, &plug, &score) != KERN_SUCCESS) {
            fprintf(stderr, "could not create USB plugin\n"); IOObjectRelease(svc); continue; }
        IOUSBDeviceInterface **dev = NULL;
        (*plug)->QueryInterface(plug, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID), (LPVOID *)&dev);
        (*plug)->Release(plug);
        IOObjectRelease(svc);
        if (!dev) { fprintf(stderr, "no device interface\n"); continue; }
        UInt8 buf[8] = {0};
        IOUSBDevRequestTO req = {
            .bmRequestType = 0xC1, .bRequest = 2, .wValue = 0, .wIndex = 0,
            .wLength = sizeof buf, .pData = buf,
            .noDataTimeout = 5000, .completionTimeout = 5000 };
        IOReturn r = (*dev)->DeviceRequestTO(dev, &req);
        if (r == kIOReturnSuccess) {
            for (unsigned i = 0; i < req.wLenDone; i++) printf("%02x", buf[i]);
            printf("\n");
            found = 1;
        } else {
            fprintf(stderr, "DeviceRequest error 0x%08x\n", r);
        }
        (*dev)->Release(dev);
        if (found) break;
    }
    IOObjectRelease(it);
    return found ? 0 : 1;
}
