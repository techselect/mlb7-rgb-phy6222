# Home Assistant integration (`mlb7_rgb`)

A custom integration that exposes the MLB7-1097-RGB (running this project's firmware) as a native Home
Assistant `light` entity with RGB, brightness, effects, and a per-pixel service.

## Install
1. Copy `custom_components/mlb7_rgb/` into your Home Assistant `config/custom_components/` directory.
2. Restart Home Assistant.
3. The light should be **auto-discovered** over Bluetooth (by local name `MLB7-1097-RGB` or service
   UUID `0xFFF0`). Otherwise add it via **Settings → Devices & Services → Add Integration → "MLB7-1097-RGB Light"**.

## Requirements
- Home Assistant with the **Bluetooth** integration working — either a local Bluetooth adapter on the
  HA host, or an **ESPHome Bluetooth proxy** within range of the light. Any `connectable` Bluetooth
  source HA supports will work; the integration connects through HA's Bluetooth stack
  (`bluetooth.async_ble_device_from_address`), so it doesn't care which adapter/proxy provides it.
- Python deps are declared in `manifest.json` (`bleak`, `bleak-retry-connector`) and installed by HA.

## What you get
- A **`light`** entity: on/off, `ColorMode.RGB`, brightness, and effects **Solid / Rainbow / Breathe /
  Chase**.
- A **`mlb7_rgb.set_pixel`** service: set one LED (`index` 0..31, or 255 for all) to an `rgb_color`.

Example service call:
```yaml
service: mlb7_rgb.set_pixel
target:
  entity_id: light.mlb7_1097_rgb
data:
  index: 5
  rgb_color: [0, 255, 0]
```

## How it works
`light.py` keeps a **persistent `BleakClient`** (via `bleak-retry-connector`) for instant response and
auto-reconnect when the light is power-cycled; writes are serialized with a lock and retried once on a
dropped link. HA light commands map to the firmware opcodes (see [`../docs/PROTOCOL.md`](../docs/PROTOCOL.md)):
RGB → `02`, effect → `04`, brightness → `03`, on/off → `01`, `set_pixel` → `05`.

## Notes
- `const.py` has `DEFAULT_MAC = 66:55:44:33:22:11` and the effect map. If you changed the firmware's
  MAC, update discovery/entry accordingly.
- `manifest.json` `documentation` and `codeowners` are placeholders — set them to your fork.


## Examples

Assumes the entity is `light.mlb7_1097_rgb` (yours may differ — check **Developer Tools → States**).

### Turn on warm orange at low brightness
```yaml
service: light.turn_on
target: { entity_id: light.mlb7_1097_rgb }
data:
  rgb_color: [255, 80, 0]
  brightness: 60
```

### Use an effect
```yaml
service: light.turn_on
target: { entity_id: light.mlb7_1097_rgb }
data:
  effect: Rainbow        # Solid | Rainbow | Breathe | Chase
```

### Set a single pixel (or all) via the custom service
```yaml
service: mlb7_rgb.set_pixel
target: { entity_id: light.mlb7_1097_rgb }
data:
  index: 5               # 0..31, or 255 for all
  rgb_color: [0, 255, 0]
```

### Automation — rainbow at sunset, off at sunrise
```yaml
automation:
  - alias: "MLB7 rainbow at sunset"
    trigger: { platform: sun, event: sunset }
    action:
      - service: light.turn_on
        target: { entity_id: light.mlb7_1097_rgb }
        data: { effect: Rainbow, brightness: 120 }
  - alias: "MLB7 off at sunrise"
    trigger: { platform: sun, event: sunrise }
    action:
      - service: light.turn_off
        target: { entity_id: light.mlb7_1097_rgb }
```

### Lovelace card
```yaml
type: light
entity: light.mlb7_1097_rgb
name: Light Bar
```
