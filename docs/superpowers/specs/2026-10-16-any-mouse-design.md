# Any mouse: detection, registry, optional online lookup

Goal: plug in any mouse and Perch notices it, registers it, and offers a proper device (name, photo, buttons, settings). Logitech and known ELECOM mice also read their own settings. An optional online lookup finds the photo and button names; the user approves before anything is saved.

## Decisions
- `DeviceKind` becomes an open, string-backed ID type (`RawRepresentable`, `Codable`, `Hashable`). The six built-ins keep their names (`.istPro`, ...) and raw values, so existing config loads unchanged. New mice get IDs `usb-<vid>-<pid>` (hex, 4 digits).
- `DeviceRegistry` (`devices.json` beside the config): name, maker, vid/pid, button count, photo path, button names, flags (hasScrollWheel, isTrackball, vendor family). Built-in devices are not stored.
- Detection: one HID watcher lists mice (page 0x01 usage 0x02), skips Apple (0x05AC). Logitech HID++ and known ELECOM PIDs keep their paths; the rest are "new". New mice appear as a quiet card on Home plus a menu-bar badge; nothing is saved until the user sets it up.
- Generic input: buttons observed without seizing (as the Superstrike); original click swallowed only when bound. Buttons page pins come from the reported button count.
- Known-mouse table: built-in names/art/button names; ELECOM entries seeded from Mouse Assistant's database; Logitech name comes from HID++.
- Online lookup: optional; Claude API (`claude-sonnet-5-5`) with web search; sends only maker, USB product name, vid/pid, button count. Approval sheet (name, up to 3 candidate photos with source links, suggested button names) before anything is saved. Images downloaded only after approval, verified as images, size-capped. API key in the Keychain. Results are untrusted data.
- Failure: no key / lookup failure falls back to manual name + dropped photo. "Forget this mouse" removes the entry and its settings.

## Build order
1. Open `DeviceKind` (refactor, all tests green).
2. Registry + detection + generic buttons.
3. Known table + manual setup sheet.
4. Logitech/ELECOM auto-capabilities.
5. Online lookup + approval sheet.

## Tests
Registry round trip, ID generation, old-config compatibility, layout from button count, lookup response parsing (including malformed).
