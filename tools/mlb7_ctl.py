#!/usr/bin/env python3
"""Windows BLE controller for MLB7-1097-RGB (custom extBlePeripheral firmware)."""

import asyncio
import sys
from bleak import BleakClient, BleakScanner

DEFAULT_MAC = "66:55:44:33:22:11"
CHAR5_UUID = "0000fff5-0000-1000-8000-00805f9b34fb"
SERV_UUID = "0000fff0-0000-1000-8000-00805f9b34fb"
IBEACON_PREFIX = bytes.fromhex("0215fda50693a4e2")


def is_mlb7_adv(device, adv) -> bool:
    if device.address.upper() == DEFAULT_MAC:
        return True
    name = (device.name or adv.local_name or "").upper()
    if "PHY+" in name or "MLB7" in name:
        return True
    if SERV_UUID in [u.lower() for u in (adv.service_uuids or [])]:
        return True
    mfg = (adv.manufacturer_data or {}).get(0x004C, b"")
    if mfg.startswith(IBEACON_PREFIX):
        return True
    return False


def parse_args_to_payload(args: list[str]) -> bytes:
    if not args:
        raise ValueError("No command given")
    cmd = args[0].lower()
    if cmd == "on":
        return bytes([0x01, 0x01])
    if cmd == "off":
        return bytes([0x01, 0x00])
    if cmd == "color" and len(args) == 4:
        r, g, b = (int(x, 0) & 0xFF for x in args[1:4])
        return bytes([0x02, r, g, b])
    if cmd in ("bri", "brightness") and len(args) == 2:
        return bytes([0x03, int(args[1], 0) & 0xFF])
    if cmd == "solid":
        return bytes([0x04, 0x00])
    if cmd == "rainbow":
        return bytes([0x04, 0x01])
    if cmd == "breathe":
        return bytes([0x04, 0x02])
    if cmd == "chase":
        return bytes([0x04, 0x03])
    if cmd == "led" and len(args) == 5:
        idx = 0xFF if args[1].lower() == "all" else (int(args[1], 0) & 0xFF)
        r, g, b = (int(x, 0) & 0xFF for x in args[2:5])
        return bytes([0x05, idx, r, g, b])
    if cmd == "raw" and len(args) >= 2:
        hex_str = "".join(args[1:]).replace(" ", "")
        return bytes.fromhex(hex_str)
    raise ValueError(f"Unknown or invalid command: {' '.join(args)}")


async def cmd_scan() -> None:
    print("Scanning 5s for BLE devices...")
    found = await BleakScanner.discover(timeout=5.0, return_adv=True)
    for addr, (dev, adv) in found.items():
        tag = "[MLB7]" if is_mlb7_adv(dev, adv) else "      "
        name = dev.name or adv.local_name or "None"
        mfg = {hex(k): v.hex() for k, v in (adv.manufacturer_data or {}).items()}
        print(f"  {tag} {addr}  rssi={adv.rssi}  name={name}  mfg={mfg}")


async def send_once(payload: bytes, mac: str) -> None:
    async with BleakClient(mac, timeout=15.0) as client:
        await client.write_gatt_char(CHAR5_UUID, payload, response=False)
        print(f"Sent to {mac}: {payload.hex(' ')}")


async def interactive_shell(mac: str) -> None:
    print(f"Connecting to {mac}...")
    async with BleakClient(mac, timeout=15.0) as client:
        print("Connected! Commands: on | off | color R G B | bri N | rainbow | breathe | chase | solid | led IDX R G B | raw HEX | quit")
        while True:
            try:
                line = await asyncio.to_thread(input, "mlb7> ")
            except EOFError:
                break
            parts = line.strip().split()
            if not parts:
                continue
            if parts[0].lower() in ("q", "quit", "exit"):
                break
            try:
                payload = parse_args_to_payload(parts)
                await client.write_gatt_char(CHAR5_UUID, payload, response=False)
                print(f"  -> {payload.hex(' ')}")
            except Exception as exc:
                print(f"  Error: {exc}")


def main() -> None:
    raw_args = sys.argv[1:]
    mac = DEFAULT_MAC
    args: list[str] = []
    i = 0
    while i < len(raw_args):
        if raw_args[i] == "--mac" and i + 1 < len(raw_args):
            mac = raw_args[i + 1]
            i += 2
        else:
            args.append(raw_args[i])
            i += 1

    if not args or args[0].lower() in ("-h", "--help", "help"):
        print(__doc__)
        print("Usage:")
        print("  python mlb7_ctl.py scan")
        print("  python mlb7_ctl.py on | off | rainbow | breathe | chase | solid")
        print("  python mlb7_ctl.py color <R> <G> <B>")
        print("  python mlb7_ctl.py bri <0..255>")
        print("  python mlb7_ctl.py led <0..31|all> <R> <G> <B>")
        print("  python mlb7_ctl.py raw <hexbytes>")
        print("  python mlb7_ctl.py interactive")
        return

    if args[0].lower() == "scan":
        asyncio.run(cmd_scan())
    elif args[0].lower() in ("i", "interactive"):
        asyncio.run(interactive_shell(mac))
    else:
        payload = parse_args_to_payload(args)
        asyncio.run(send_once(payload, mac))


if __name__ == "__main__":
    main()
