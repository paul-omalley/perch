# Insta360 Link support (archived 2026-10-17)

Built and working (aim, zoom, focus, preview with click-to-aim, image settings, HDR, exposure, AI tracking, gestures, saved
positions, privacy, and a "Camera" group of mouse-button actions), then removed from the app. Notes on what was learnt are in
`PROTOCOL.md` (also `docs/insta360-link-protocol.md`).

Contents: `Sources/CUVC` (C USB control shim), `Sources/CameraModel.swift` (RemapperCore), `Sources/Camera/*` and
`Sources/CameraPages.swift` (app), `Insta360-Link.png` (a product photo; kept on the owner's disk but git-ignored, so it is NOT in the repository: fetch Insta360's own picture again if you restore this), `Perch.entitlements`, `Tests/CameraModelTests.swift.txt`.

To put it back:
1. Add the `CUVC` target to `Package.swift` and make `TrackballRemapper` depend on it; move the other sources back in place.
2. `DeviceKind`: add `insta360Link` (built in, `isCamera`, not Logitech, no wheel), `AppConfig.camera: CameraConfig?`.
3. Settings: camera pages in `SettingsPage`, `pages(for:)`, routing in `SettingsContentRoot`; `DevicePicture` uses `CameraGlyph`.
4. `ActionCatalog` "Camera" group, `SystemActions.cameraHandler`, and `AppDelegate` wiring (service, connection, camera actions).
5. `Info.plist` `NSCameraUsageDescription`; with a signing identity add `Perch.entitlements` to `codesign`.
6. Insta360 Link Controller must be closed while Perch controls the camera (it holds the control channel).
