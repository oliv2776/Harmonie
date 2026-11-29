// Réénumération USB d'un périphérique par logiciel.
// IOUSBLib est déprécié mais reste le seul moyen public d'appeler
// USBDeviceReEnumerate, indispensable pour réarmer un endpoint figé.
#include "HarmonyUSBReset.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <IOKit/usb/USBSpec.h>

int harmony_usb_re_enumerate(uint16_t vendor_id, uint16_t product_id) {
    int vid = vendor_id;
    int pid = product_id;

    CFMutableDictionaryRef match = IOServiceMatching(kIOUSBDeviceClassName);
    if (!match) return -1;
    CFNumberRef vidRef = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &vid);
    CFNumberRef pidRef = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &pid);
    CFDictionarySetValue(match, CFSTR(kUSBVendorID), vidRef);
    CFDictionarySetValue(match, CFSTR(kUSBProductID), pidRef);
    CFRelease(vidRef);
    CFRelease(pidRef);

    io_iterator_t iter = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter) != KERN_SUCCESS) return -1;

    io_service_t svc = IOIteratorNext(iter);
    IOObjectRelease(iter);
    if (!svc) return -1;

    IOCFPlugInInterface **plugIn = NULL;
    SInt32 score = 0;
    IOReturn kr = IOCreatePlugInInterfaceForService(svc, kIOUSBDeviceUserClientTypeID,
                                                    kIOCFPlugInInterfaceID, &plugIn, &score);
    IOObjectRelease(svc);
    if (kr != KERN_SUCCESS || !plugIn) return -2;

    IOUSBDeviceInterface500 **dev = NULL;
    HRESULT hr = (*plugIn)->QueryInterface(plugIn,
                                           CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID500),
                                           (LPVOID *)&dev);
    (*plugIn)->Release(plugIn);
    if (hr || !dev) return -3;

    (*dev)->USBDeviceOpen(dev);           // peut échouer si déjà ouvert : sans conséquence
    kr = (*dev)->USBDeviceReEnumerate(dev, 0);
    (*dev)->Release(dev);

    return (kr == kIOReturnSuccess) ? 0 : (int)kr;
}
