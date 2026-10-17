#include "cuvc.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/usb/IOUSBLib.h>
#include <stdlib.h>

struct cuvc_device {
    IOUSBDeviceInterface942 **dev;
    int opened;
};

static io_service_t find_service(int vendor, int product) {
    CFMutableDictionaryRef match = IOServiceMatching("IOUSBHostDevice");
    if (!match) return 0;
    CFNumberRef v = CFNumberCreate(NULL, kCFNumberIntType, &vendor);
    CFNumberRef p = CFNumberCreate(NULL, kCFNumberIntType, &product);
    CFDictionarySetValue(match, CFSTR("idVendor"), v);
    CFDictionarySetValue(match, CFSTR("idProduct"), p);
    CFRelease(v); CFRelease(p);
    return IOServiceGetMatchingService(kIOMainPortDefault, match);   // consumes `match`
}

int cuvc_present(int vendor, int product) {
    io_service_t s = find_service(vendor, product);
    if (!s) return 0;
    IOObjectRelease(s);
    return 1;
}

cuvc_device *cuvc_open(int vendor, int product, int *error) {
    io_service_t s = find_service(vendor, product);
    if (!s) { if (error) *error = (int)kIOReturnNoDevice; return NULL; }
    IOCFPlugInInterface **plug = NULL; SInt32 score = 0;
    IOReturn rc = IOCreatePlugInInterfaceForService(s, kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID, &plug, &score);
    IOObjectRelease(s);
    if (rc != kIOReturnSuccess || !plug) { if (error) *error = (int)rc; return NULL; }
    IOUSBDeviceInterface942 **dev = NULL;
    (*plug)->QueryInterface(plug, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID942), (LPVOID *)&dev);
    IODestroyPlugInInterface(plug);
    if (!dev) { if (error) *error = (int)kIOReturnUnsupported; return NULL; }
    rc = (*dev)->USBDeviceOpen(dev);
    if (rc != kIOReturnSuccess) { (*dev)->Release(dev); if (error) *error = (int)rc; return NULL; }
    cuvc_device *d = calloc(1, sizeof *d);
    d->dev = dev; d->opened = 1;
    if (error) *error = 0;
    return d;
}

void cuvc_close(cuvc_device *d) {
    if (!d) return;
    if (d->opened) (*d->dev)->USBDeviceClose(d->dev);
    (*d->dev)->Release(d->dev);
    free(d);
}

int cuvc_control(cuvc_device *d, uint8_t request, uint8_t unit, uint8_t selector, uint8_t interface,
                 uint8_t *data, uint16_t length) {
    if (!d) return (int)kIOReturnNoDevice;
    int in = (request & 0x80) != 0;
    IOUSBDevRequest r = {
        .bmRequestType = USBmakebmRequestType(in ? kUSBIn : kUSBOut, kUSBClass, kUSBInterface),
        .bRequest = request,
        .wValue = (uint16_t)(selector << 8),
        .wIndex = (uint16_t)((unit << 8) | interface),
        .wLength = length,
        .pData = data,
    };
    return (int)(*d->dev)->DeviceRequest(d->dev, &r);
}
