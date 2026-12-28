# Desk KVM Mode

Desk KVM Mode lets you adjust external monitor brightness, contrast and input source over DDC/CI, optionally switch paired Logitech Easy-Switch hosts, and run named one-click desk presets on both Windows and macOS.

## What it controls

- **Monitor brightness and contrast (DDC/CI):** Reads and writes VCP codes `0x10` (brightness) and `0x12` (contrast), scaled cleanly against each monitor's reported maximum value.
- **Monitor input source (DDC/CI):** Writes VCP code `0x60` for common inputs (`hdmi1`, `hdmi2`, `hdmi3`, `dp1`, `dp2`, `usbc`, `dvi1`, `dvi2`, `vga1`) or any raw code (`0x00` to `0xFF`). Reply values are masked to the low byte so high flag bits do not confuse input matching.
- **Opt-in Logitech Easy-Switch host switching:** Disabled by default. When you turn on **Allow Easy-Switch host switching** in Desk KVM settings, Perch may send HID++ `ChangeHost` (`0x1814` fn1) to paired slots only. Unpaired slots are always refused, and all other HID++ policy restrictions remain strictly enforced.
- **Named Desk KVM presets:** Starter templates include **Switch to Mac**, **Switch to PC**, **Bright Day** and **Evening**. Presets always apply DDC/CI monitor changes first and optional Easy-Switch host switching last, because switching Easy-Switch disconnects the mouse from the current computer immediately.

A `--display` value that is a whole number picks the monitor in that position before it is matched against names.

## HDR

A monitor in HDR mode usually locks its brightness and contrast, while still accepting the command. Perch shows whether HDR is on for each monitor
(`hdr` in the monitor's JSON), reads each value back after setting it, and says which monitor did not take it. On the Mac, HDR is matched to a monitor
by its name, and is left out when two screens of one name differ.

## Platform notes

- **Windows:** Uses `dxva2.dll` physical monitor handles (`GetVCPFeatureAndVCPFeatureReply` and `SetVCPFeature`) matched against `user32.dll` display IDs. All DDC/CI I/O runs off the UI thread with serialised access, a 50 ms settle delay and one retry. Built-in laptop panels gracefully report DDC/CI as unsupported.
- **macOS:** Uses `IOAVService` resolved dynamically via `dlsym` on Apple Silicon (`DCPAVServiceProxy` entries marked `External`), serialised on a background queue with 50 ms settle delays and two write retries. On Intel Macs or environments without `IOAVService`, Desk KVM degrades gracefully without errors.

## Settings, Home, tray and sync

- Open **Presenting > Desk KVM** to refresh monitors, tweak brightness/contrast sliders, pick an input source, opt into Easy-Switch host switching, or edit and delete presets (deleting offers 10-second Undo).
- Pin saved presets to **Home** as quick action tiles (`desk-kvm:<id>`).
- Run saved presets or quick brightness steps (`100%`, `75%`, `50%`, `25%`) from the **Desk KVM** subpage in the tray / menu bar panel.
- Search finds Desk KVM settings and every saved preset directly.
- Settings and presets sync across machines as `global/deskKvm`.

## CLI and API v2

```text
perch desk-kvm read
perch desk-kvm brightness --value 75
perch desk-kvm brightness --value 60 --display "Dell"
perch desk-kvm contrast --value 70
perch desk-kvm input --source usbc
perch desk-kvm input --source dp1 --display all
perch desk-kvm host --channel 2
perch desk-kvm preset --name "Switch to Mac"
```

- `desk-kvm.read`, `desk-kvm.brightness` and `desk-kvm.contrast` are `safe`.
- `desk-kvm.input`, `desk-kvm.host` and `desk-kvm.preset` are `guarded` (blocked from `perch://` links unless links are allowed to run any command).
