# ELECOM IST Pro: what Mouse Assistant sends (captured 2026-10-16)

Captured with an ad-hoc-signed copy of Mouse Assistant under lldb (`trace.py` in this folder; the 578 MB app copy was deleted on 2026-10-17 and can be remade by copying the installed Mouse Assistant, re-signing it ad hoc with its own bundle identifier and running `trace.py` under `lldb -p`), while
the owner changed the stage-2 resolution from 1000 to 1100 and back. HID feature reports, report ID 5, 64 bytes.

Direct to the wired "ELECOM IST PRO" (0x056E:0x018A):
  set stage N : 05 00 62 01 <id> 00 <cpi/100> 00 ...   id 5,6,7 = stage 1,2,3   (1100 CPI -> 0x0B)
  commit      : 05 00 62 40 01 00 00 00 ...
  reply (GET) : 05 00 62 21 <id> 00 <value> 00 <tail>   (0x21 = 0x01 | 0x20, echo)
Through the Bridge G1000 dongle (0x1A9) the same payloads carry a routing byte 04 before the 00:
  05 04 00 62 01 <id> 00 <cpi/100> 00 ...   (reply first shows 05 80 ... then 05 04 00 62 21 ...)
Polling every ~1.1 s (reads): 05 00 00 -> status 05 00 00 6e 05 a9 01 05 00 01 00 02 ...;  05 00 02 -> 05 00 02 21 09 a9 01 ...
The app wrote all three stages each time (5, value, 15) then committed. It does NOT read the stages back
from the mouse; its UI uses its own database. The IstPro::Crypto encrypt/decrypt were never called here.
Stage range per Mouse Assistant data: 1..120 (100..12000 CPI), three stages, default 5/10/15.
Unknown: button-profile writes (setEahp1901/1902?), report rate, what the commit's reply value means.
