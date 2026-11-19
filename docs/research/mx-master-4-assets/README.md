# MX Master 4 assets copied from Logi Options+

Copied on 2026-11-19 from the Logi Options+ install on Paul's Mac (Options+ 2.9.994631, depot builds 881239 and 888213, which hold identical copies). Personal use only, in this private repository, on the same terms as `Resources/VendorArt/README.txt`. Nothing under /Applications or ~/Library was changed: files were copied, never edited in place.

Report: `../2026-11-19-mx-master-4-logi-options-plus.md`.

Depot root: `/Library/Application Support/Logi/LogiOptionsPlus/depots/888213/`. Options+ names the MX Master 4 depot by a UUID, not by model, which is why an earlier search for `mx_master_4` found nothing. Its `manifest.json` declares `modelId: 2b042`.

## Files

| Path here | Source | What it is |
|---|---|---|
| `MX-Master-4.png` | converted with `sips` from `mx_master_4_depot_2334eaeb/side_core.webp` | **Perch-ready art.** The angled side view the buttons page uses (`device_buttons_image`), 656 x 1024. Converted the same way Perch's `MX-Master-3S.png` was made: `sips -s format png side_core.webp` on the 3S depot gives a file byte-identical to `Resources/VendorArt/MX-Master-3S.png`. Copy to `Resources/VendorArt/` and `windows/src/Perch.Windows/Assets/VendorArt/` (and `Perch.Devices`) when the kind is added |
| `MX-Master-4-front_core.png` | `front_core.webp`, converted | top view (`device_image`), 705 x 1024 |
| `MX-Master-4-back_core.png` | `back_core.webp`, converted | underside (`device_easyswitch_image`, Easy-Switch button and three channel LEDs), 705 x 1024 |
| `mx_master_4_depot_2334eaeb/` | `depots/888213/2334eaeb-eeeb-4249-abfd-67002f421230/` (whole folder, original names) | the MX Master 4 depot |
| `mx_master_4_depot_2334eaeb/manifest.json` | same | which image each page uses, per colour variant (`2b042` core plus `2b042_ext1` to `_ext7`) |
| `mx_master_4_depot_2334eaeb/core_metadata.json` | same | **pin positions** (marker x and y in percent of the image) for every slot: buttons, gesture directions, point/scroll/press settings, haptics, Easy-Switch |
| `mx_master_4_depot_2334eaeb/default_configurations.json` | same | factory defaults per feature: `HAPTIC_FEEDBACK_19B0`, `SPECIAL_KEYS_1B04` (default action per CID), `POINTER_SPEED`, `HIGH_RESOLUTION_SCROLLING_2121`, `THUMB_WHEEL_2150_SETTINGS`, `SMARTSHIFT` |
| `mx_master_4_depot_2334eaeb/haptic_config.json` | same | haptic event sources (Actions Ring, gestures, switch screens), the waveform each event plays, and the waveform name to ID table |
| `mx_master_4_depot_2334eaeb/defaults_slot.json` | same | default card per slot (global and per app) |
| `mx_master_4_depot_2334eaeb/availability_slots.json` | same | which action categories each slot accepts |
| `mx_master_4_depot_2334eaeb/recommendation_slots.json` | same | per-app suggested actions |
| `mx_master_4_depot_2334eaeb/OnboardData.json` | same | onboarding slides (also carries pin positions) |
| `mx_master_4_depot_2334eaeb/front_*.webp`, `side_*.webp`, `back_*.webp`, `*_ext_6.png`, `*_ext_7.png` | same | device art: core colour plus 7 colour variants, three views each |
| `mx_master_4_depot_2334eaeb/gesture_zone*.webp`, `ripple-hotspot*.webp` | same | gesture overlay and hotspot ripple used in onboarding |
| `mx_master_4_depot_2334eaeb/action_ring_default.webp`, `action_ring_plugin.webp` | same | Actions Ring previews |
| `mx_master_4_depot_2334eaeb/actions_zone/` | same | Actions Ring ("actions zone") animations, light and dark |
| `mx_master_4_depot_2334eaeb/app_icons/` | same | app icons for the per-app recommendations |
| `actions_ring_depot_88b73d28/` | `depots/888213/88b73d28-24d8-47bd-84a2-c45cad5640d3/` (whole folder) | the **Actions Ring** virtual device (`modelId 10000000`, slot prefix `radial-menu-virtual-device-10000000`): its 8 default slots (`defaults_slot.json`, CIDs c408 to c415), ring icons (`actions.bundle/`), tour videos and strings |
| `mx_master_4_strings_49a3cbfc/en-US.yaml` | `depots/888213/49a3cbfc-6157-4d84-b165-370086b0d455_strings/strings/en-US.yaml` | English UI strings for the MX Master 4 pages: haptic intensities, button sensitivity, Haptic Sense Panel, Actions Ring, copy-settings-from-3S |

Not copied on purpose: `devio_cache/*.xml` (cached HID++ replies, which include the mouse's serial number; decoded in the report instead), `settings.db` (holds account data; the MX Master 4 settings are summarised in the report), `paired.xml` and `flow/devices/*.xml` (identifiers).

## Developer Edition art (2026-11-19, Paul's choice)

Paul does not own it but prefers how it looks, so Perch uses the `2b042_ext6` colour variant (light grey top, charcoal body, lime accents, code motifs and a "Hello, World!" print; Options+ labels the print "Special Edition") as the MX Master 4 picture. Geometry is identical to the standard colourway, so the pin positions in `core_metadata.json` apply unchanged.

| File | Now | Source |
|---|---|---|
| `MX-Master-4.png` | Developer Edition angled side view (buttons page) | `side_ext_6.png` (already PNG, 657 x 1024) |
| `MX-Master-4-front_core.png` | Developer Edition top view | `front_ext_6.png` |
| `MX-Master-4-back_core.png` | Developer Edition underside | `back_ext_6.png` |
| `MX-Master-4-standard.png`, `-front_standard.png`, `-back_standard.png` | the original standard graphite art, kept in case Paul changes his mind | `side_core`, `front_core`, `back_core` |

Variant `2b042_ext7` is a white and red technical-drawing edition (also "Special Edition"); variants 1 to 5 are plain colourways.
