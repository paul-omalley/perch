#ifndef CUVC_H
#define CUVC_H

#include <stdint.h>

/// A USB Video Class device, opened for control requests only (no streaming).
typedef struct cuvc_device cuvc_device;

/// True if a device with this USB vendor/product ID is plugged in.
int cuvc_present(int vendor, int product);

/// Opens the device (not exclusive of the camera stream). Returns NULL, and sets *error to an IOReturn, on failure.
cuvc_device *cuvc_open(int vendor, int product, int *error);

void cuvc_close(cuvc_device *device);

/// One class-specific control request to the video control interface.
/// `request`: UVC bRequest (0x01 SET_CUR, 0x81 GET_CUR, 0x82 GET_MIN, 0x83 GET_MAX, 0x84 GET_RES, 0x85 GET_LEN,
/// 0x86 GET_INFO, 0x87 GET_DEF). `unit` is the entity ID (0 for the interface itself). Returns an IOReturn (0 = ok).
int cuvc_control(cuvc_device *device, uint8_t request, uint8_t unit, uint8_t selector, uint8_t interface,
                 uint8_t *data, uint16_t length);

#endif
