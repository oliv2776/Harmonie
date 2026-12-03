// Force la réénumération USB d'un périphérique — équivalent logiciel d'un
// débranchement/rebranchement, pour débloquer un endpoint interrupt figé.
#include <stdio.h>
#include <stdlib.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <IOKit/usb/USBSpec.h>
#include <IOKit/IOCFPlugIn.h>

int main(int argc, char **argv) {
    int vid = argc > 1 ? (int)strtol(argv[1], NULL, 0) : 0x046D;
    int pid = argc > 2 ? (int)strtol(argv[2], NULL, 0) : 0xC12B;

    CFMutableDictionaryRef match = IOServiceMatching(kIOUSBDeviceClassName);
    CFNumberRef vidRef = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &vid);
    CFNumberRef pidRef = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &pid);
    CFDictionarySetValue(match, CFSTR(kUSBVendorID), vidRef);
    CFDictionarySetValue(match, CFSTR(kUSBProductID), pidRef);
    CFRelease(vidRef); CFRelease(pidRef);

    io_iterator_t iter = 0;
    kern_return_t kr = IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter);
    if (kr != KERN_SUCCESS) { printf("matching failed 0x%x\n", kr); return 1; }

    io_service_t svc = IOIteratorNext(iter);
    IOObjectRelease(iter);
    if (!svc) { printf("périphérique introuvable (vid=0x%04x pid=0x%04x)\n", vid, pid); return 2; }

    IOCFPlugInInterface **plugIn = NULL;
    SInt32 score = 0;
    kr = IOCreatePlugInInterfaceForService(svc, kIOUSBDeviceUserClientTypeID,
                                           kIOCFPlugInInterfaceID, &plugIn, &score);
    if (kr != KERN_SUCCESS || !plugIn) { printf("plug-in failed 0x%x\n", kr); return 3; }

    IOUSBDeviceInterface500 **dev = NULL;
    HRESULT hr = (*plugIn)->QueryInterface(plugIn,
        CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID500), (LPVOID *)&dev);
    (*plugIn)->Release(plugIn);
    if (hr || !dev) { printf("QueryInterface failed 0x%x\n", (unsigned)hr); return 4; }

    kr = (*dev)->USBDeviceOpen(dev);
    if (kr != KERN_SUCCESS) {
        printf("USBDeviceOpen 0x%x (accès refusé — l'interface est peut-être déjà ouverte)\n", kr);
    }

    kr = (*dev)->USBDeviceReEnumerate(dev, 0);
    printf("USBDeviceReEnumerate -> 0x%x %s\n", kr, kr == KERN_SUCCESS ? "(OK)" : "(échec)");
    (*dev)->Release(dev);
    IOObjectRelease(svc);
    return kr == KERN_SUCCESS ? 0 : 5;
}
