# BLE control protocol

- **Device name (advertised):** `MLB7-1097-RGB`
- **Default MAC:** `66:55:44:33:22:11` (public; set in firmware, changeable)
- **Advertising:** legacy connectable `ADV_IND`, 1M PHY (visible to any scanner / HA BlueZ)
- **Service UUID:** `0000fff0-0000-1000-8000-00805f9b34fb` (`0xFFF0`)
- **Control characteristic:** `0000fff5-0000-1000-8000-00805f9b34fb` (`0xFFF5`), **Write Without Response**

Write a command as raw bytes to `0xFFF5`. The first byte is the opcode.

| Bytes | Command | Notes |
|---|---|---|
| `01 00` | Power OFF | framebuffer blanked (state kept) |
| `01 01` | Power ON | |
| `02 RR GG BB` | Solid color | sets effect = Solid, power ON |
| `03 BB` | Brightness | `0..255`, software scale over the whole strip |
| `04 00` | Effect: Solid | |
| `04 01` | Effect: Rainbow | scrolling color wheel |
| `04 02` | Effect: Breathe | triangle dim of the current solid color |
| `04 03` | Effect: Chase | 3-LED comet of the current solid color |
| `05 IDX RR GG BB` | Single LED | `IDX` 0..31, or `0xFF` = all; sets effect = Solid |
| `06 START RR GG BB [RR GG BB ...]` | Bulk per-LED | writes consecutive LEDs from index `START`; uses the full written length |

Notes
- There are **32** LEDs (`MLB7_NLED`).
- Colors are sent R,G,B; the firmware reorders to WS2812 GRB on the wire.
- Effects animate on a ~40 ms (25 fps) tick; solid/single/bulk are static until the next write.
- Opcode `0` is reserved by the stock sample's notify-test timer and is not used for LED control.

Example (bulk-set pixels 0,1,2 to red, green, blue): `06 00 FF0000 00FF00 0000FF`.
