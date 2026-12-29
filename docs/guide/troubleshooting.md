# Troubleshooting

[All docs](../README.md) · [Home](../../README.md)

| Problem | Try this |
|:--|:--|
| Buttons do nothing | Grant Accessibility and Input Monitoring, then quit and reopen Perch |
| Magnifier or zoom is blank | Grant Screen Recording |
| IST Pro buttons 6 to 8 do nothing on Windows | Store the three keys on the mouse ([how](mice.md#elecom-ist-pro-buttons-on-windows)) |
| A button does two things | Quit ELECOM Mouse Assistant, Logi Options+, and G HUB |
| Keyboard doesn't appear | Use a USB cable. On split boards, try the other half |
| Karabiner-Elements has your keyboard | Quit Karabiner |
| `perch` says Perch isn't running | Start Perch, or add `--launch` |
| Something else | Run `perch doctor`, then `perch log tail` |

## Replacing vendor apps

Perch covers the day-to-day jobs of Mouse Assistant, Options+, and Scroll Reverser for supported devices. It doesn't update firmware or pair receivers, so keep the vendor apps installed for that. Just don't run them at the same time.
