# Insta360 Link support

Goal: control Paul's Insta360 Link (USB 2E1A:4C01, UVC) from Perch so Insta360 Link Controller is not needed.

## What the camera exposes (read from its descriptors, 2026-10-17)
- Camera terminal (unit 1): focus abs/auto, zoom abs (100-400), pan/tilt abs+rel (pan +-522000, tilt -324000..360000, units 1/3600 deg), roll abs (-100..100).
- Processing unit (5): brightness, contrast, hue, saturation, sharpness (0-100), white balance temp (2000-10000 K) + auto, power line frequency (0-3).
- Extension units 9 (30 controls), 10 (6), 11 (5): vendor specific (HDR, FOV, exposure, ... to be identified by diffing dumps while Paul changes settings in Insta360's app).
- Insta360's AI features (tracking `lighttrack_shufflenet`, gestures `cls_gesture_3M`, neural presets, SmartWhiteboard, DeskView) run on the Mac inside its app. The camera only receives pan/tilt/zoom.

## Scope (Paul's choice)
Pan/tilt/zoom/roll/focus; image settings; saved positions + privacy position (also usable as mouse-button actions); AI tracking (Perch's own tracker, Vision framework, steering the gimbal); HDR/FOV/exposure (vendor controls); gesture control (Vision hand pose). Not DeskView/whiteboard.

## Design
- C shim target `CUVC` (IOUSBLib macros are not importable in Swift): open by vid/pid, class control request on endpoint 0 with wIndex = unit<<8 | interface. Device is opened only for the duration of a burst of requests (idle close) so Insta360's app can still open it.
- `CameraService` (app): serial queue, plug/unplug polling, published state and ranges, setters that clamp.
- `DeviceKind.insta360Link` (built in, `isCamera`): Home card; workspace pages Aim / Image / Tracking instead of Settings/Buttons/Effects.
- `CameraConfig` in `AppConfig` (optional): presets, privacy position, remembered image settings.
- Phase 3: tracking needs Camera permission (NSCameraUsageDescription + com.apple.security.device.camera entitlement under hardened runtime).
- Phase 4: vendor controls via GET_INFO/GET_LEN/GET_CUR dump + diff.
