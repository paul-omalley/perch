VIA keyboard definitions, named <vendorID>-<productID> in hex (lower case). Each is the JSON the keyboard's own
configurator loads: matrix size, key positions, layout options, custom keycodes and lighting menus.
4f57-4110.json is QwertyKeys' definition for the QK Alice Duo, from https://cfg.qwertykeys.com/definitions/v3/1331118352.json
(personal use). Other VIA boards: drop their v3 definition here, or use "Load definition" in Perch.
5957-0100.json is the Keyball61 (Yowkees). Built by Perch from the firmware repo's own keyball61/via.json (GPL-2, https://github.com/Yowkees/keyball):
converted to the v3 shape (vendorProductId, menus), with no lighting menu (Paul's board has no LEDs fitted; add VIA's standard underglow menu back if lights are ever installed) and the 16 Keyball special keycodes (0x7E00 to 0x7E0F, see
keyball/lib/keyball/keycodes.md) added as customKeycodes. Personal use.
The underglow menu uses QMK's standard rgblight channel (2); the Alice's file uses 21 because QwertyKeys moved it. Neither has been read from a real Keyball.
