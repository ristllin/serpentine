#ifndef CUSB_H
#define CUSB_H
#include <stdint.h>

typedef struct cusb_device cusb_device;

/// Opens the USB device with this IORegistry entry ID. Does not claim any
/// interface, so the keyboard, mouse and audio drivers keep working.
/// Returns an IOReturn; 0 means success.
int32_t cusb_open(uint64_t registry_id, cusb_device **out);
void cusb_close(cusb_device *device);

/// One control transfer on endpoint 0. Returns an IOReturn.
int32_t cusb_control(cusb_device *device, uint8_t request_type, uint8_t request,
                     uint16_t value, uint16_t index, void *data, uint16_t length,
                     uint32_t timeout_ms, uint32_t *transferred);
#endif
