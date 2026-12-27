#include "cusb.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <stdlib.h>

struct cusb_device {
    IOUSBDeviceInterface320 **usb;
};

int32_t cusb_open(uint64_t registry_id, cusb_device **out) {
    *out = NULL;
    io_service_t service =
        IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registry_id));
    if (!service) return kIOReturnNoDevice;

    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    kern_return_t kr = IOCreatePlugInInterfaceForService(
        service, kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID, &plugin, &score);
    IOObjectRelease(service);
    if (kr != kIOReturnSuccess) return kr;
    if (!plugin) return kIOReturnNoResources;

    IOUSBDeviceInterface320 **usb = NULL;
    HRESULT hr = (*plugin)->QueryInterface(
        plugin, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID320), (LPVOID *)&usb);
    (*plugin)->Release(plugin);
    if (hr != S_OK || !usb) return kIOReturnUnsupported;

    cusb_device *device = calloc(1, sizeof *device);
    if (!device) {
        (*usb)->Release(usb);
        return kIOReturnNoMemory;
    }
    device->usb = usb;
    *out = device;
    return kIOReturnSuccess;
}

void cusb_close(cusb_device *device) {
    if (!device) return;
    (*device->usb)->Release(device->usb);
    free(device);
}

int32_t cusb_control(cusb_device *device, uint8_t request_type, uint8_t request, uint16_t value,
                     uint16_t index, void *data, uint16_t length, uint32_t timeout_ms,
                     uint32_t *transferred) {
    IOUSBDevRequestTO req = {
        .bmRequestType = request_type,
        .bRequest = request,
        .wValue = value,
        .wIndex = index,
        .wLength = length,
        .pData = data,
        .noDataTimeout = timeout_ms,
        .completionTimeout = timeout_ms,
    };
    // macOS normally allows control requests without opening the device. Only
    // open it when asked to, and never keep it open: that would lock out others.
    IOReturn kr = (*device->usb)->DeviceRequestTO(device->usb, &req);
    if (kr == kIOReturnNotOpen) {
        kr = (*device->usb)->USBDeviceOpen(device->usb);
        if (kr != kIOReturnSuccess) return kr;
        req.wLenDone = 0;
        kr = (*device->usb)->DeviceRequestTO(device->usb, &req);
        (*device->usb)->USBDeviceClose(device->usb);
    }
    if (transferred) *transferred = req.wLenDone;
    return kr;
}
