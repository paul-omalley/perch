# Insta360 Link (USB 2E1A:4C01) control protocol

Worked out on 2026-10-17 by tracing Insta360 Link Controller 2.2.5 (arm64 slice, not stripped) with lldb on a
re-signed copy: breakpoints on `MacUVCCameraControlImp::SendControllerRequeset(IOUSBDevRequest)` plus the named
`MacUVCCameraController::*` calls, matched to the app's own log (`~/Library/Application Support/Insta360 Link
Controller/log/`). Traces: `analysis/captures/insta360-link-*.log` (git-ignored).

All requests are class requests to the Video Control interface (0): `wIndex = unit << 8 | 0`, `wValue = selector << 8`,
SET_CUR 0x01, GET_CUR 0x81, GET_LEN 0x85.

## Standard UVC
Camera terminal (unit 1): zoom abs 0x0B (u16, 100-400), pan/tilt abs 0x0D (two s32, 1/3600 degree), roll 0x0F, focus 0x06, auto focus 0x08.
Processing unit (unit 5): brightness 0x02, contrast 0x03, hue 0x06, saturation 0x07, sharpness 0x08, WB temp 0x0A, WB auto 0x0B, power line 0x05.
Positive pan turns right; positive tilt looks up. While streaming the camera follows these; with nothing streaming it parks
(about pan -3, tilt -76, lens down = privacy). In portrait capture formats (1080x1920) tilt is locked.

## Vendor extension unit 9 (GUID 2d67f1fa-1bb7-9347-8c91-7b1c9b7f95f8)
| sel | size | meaning |
|---|---|---|
| 0x02 | 52 | status/command block. byte 0 = video mode (0 normal, 1 tracking, 4 whiteboard, 5 overhead, 6 desk view). Offset 38: tilt s32, pan s32, roll s32, zoom u16 (live pose). Mode writes send mode byte + zeros + `1a0e0000 1a0e0000 1a0e0000 0000` at offset 38 |
| 0x05 | 1 | gesture bits (0x0e = all three on) |
| 0x10 | 3x255 | exposure tone curve (exposure compensation is computed on the Mac and uploaded) |
| 0x14 | 240 | people the camera sees: byte 0 count, then entries of 4 float32 (x, y top-left, w, h), normalised |
| 0x15 | 8 | tracking target: two float32 (centre x, centre y), written before mode 1 |
| 0x19 | 2 | ISO (real value, manual exposure) |
| 0x1B | 2 | feature flags, 0x03F0 normally: bit 2 (0x04) HDR, bit 4 (0x10) gestures enabled |
| 0x1C | 10 | current stream: width s32, height s32, fps u16 (read only) |
| 0x1D | 2 | shutter, 1/N second (30, 50, 80, 120, 240, 640, 1250...) |
| 0x1E | 1 | exposure mode: 2 auto, 1 manual |

Turning auto exposure off: the app writes ISO 100, the current shutter, then mode 1. HDR is not offered at 4K or 50/60 fps.
Resolution is the capture format an app asks for (AVCaptureDevice.activeFormat), not a camera setting; the camera offers
landscape and portrait formats (portrait needs "portrait resolution" enabled in the device).
Desk View / Overhead / Whiteboard: the camera only changes mode; the picture correction is done on the Mac by the app's
virtual camera.
