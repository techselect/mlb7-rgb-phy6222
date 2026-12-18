"""Light platform for MLB7-1097-RGB."""

from __future__ import annotations

import asyncio
import logging
from typing import Any

from bleak import BleakClient
from bleak_retry_connector import establish_connection
import voluptuous as vol

from homeassistant.components import bluetooth
from homeassistant.components.light import (
    ATTR_BRIGHTNESS,
    ATTR_EFFECT,
    ATTR_RGB_COLOR,
    ColorMode,
    LightEntity,
    LightEntityFeature,
)
from homeassistant.config_entries import ConfigEntry
from homeassistant.const import CONF_ADDRESS
from homeassistant.core import HomeAssistant
from homeassistant.helpers import config_validation as cv, entity_platform
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .const import (
    CHAR5_UUID,
    EFFECT_LIST,
    EFFECT_MAP,
    EFFECT_RAINBOW,
    EFFECT_SOLID,
)

_LOGGER = logging.getLogger(__name__)


async def async_setup_entry(
    hass: HomeAssistant,
    entry: ConfigEntry,
    async_add_entities: AddEntitiesCallback,
) -> None:
    """Set up the MLB7-1097-RGB light entity."""
    address = entry.data[CONF_ADDRESS]
    entity = Mlb7RgbLight(hass, entry.entry_id, address)
    async_add_entities([entity])

    platform = entity_platform.async_get_current_platform()
    platform.async_register_entity_service(
        "set_pixel",
        {
            vol.Required("index"): vol.All(vol.Coerce(int), vol.Range(min=0, max=255)),
            vol.Required("rgb_color"): vol.All(
                cv.ensure_list,
                vol.Length(min=3, max=3),
                [vol.All(vol.Coerce(int), vol.Range(min=0, max=255))],
            ),
        },
        "async_set_pixel",
    )


class Mlb7RgbLight(LightEntity):
    """Representation of an MLB7-1097-RGB BLE Light Bar."""

    _attr_has_entity_name = True
    _attr_name = None
    _attr_supported_color_modes = {ColorMode.RGB}
    _attr_color_mode = ColorMode.RGB
    _attr_supported_features = LightEntityFeature.EFFECT
    _attr_effect_list = EFFECT_LIST

    def __init__(self, hass: HomeAssistant, entry_id: str, address: str) -> None:
        self.hass = hass
        self._address = address
        self._attr_unique_id = f"mlb7_rgb_{address.replace(':', '').lower()}"
        self._attr_is_on = True
        self._attr_brightness = 40
        self._attr_rgb_color = (255, 64, 0)
        self._attr_effect = EFFECT_RAINBOW
        self._lock = asyncio.Lock()
        self._client: BleakClient | None = None
        self._attr_device_info = {
            "identifiers": {("mlb7_rgb", address)},
            "name": "MLB7-1097-RGB",
            "manufacturer": "Monster Basics (Custom FW)",
            "model": "MLB7-1097-RGB (PHY6222)",
        }

    def _on_disconnect(self, _client: BleakClient) -> None:
        self._client = None

    async def async_will_remove_from_hass(self) -> None:
        """Disconnect cleanly when removed/unloaded."""
        if self._client and self._client.is_connected:
            await self._client.disconnect()
        self._client = None

    async def _ensure_connected(self) -> BleakClient | None:
        if self._client and self._client.is_connected:
            return self._client

        ble_device = bluetooth.async_ble_device_from_address(
            self.hass, self._address, connectable=True
        )
        if not ble_device:
            _LOGGER.warning("MLB7 device %s not found via HA Bluetooth", self._address)
            return None

        self._client = await establish_connection(
            BleakClient,
            ble_device,
            self._address,
            disconnected_callback=self._on_disconnect,
        )
        return self._client

    async def _send_commands(self, payloads: list[bytes]) -> None:
        async with self._lock:
            for attempt in range(2):
                client = await self._ensure_connected()
                if not client:
                    return
                try:
                    for payload in payloads:
                        await client.write_gatt_char(CHAR5_UUID, payload, response=False)
                        await asyncio.sleep(0.02)
                    return
                except Exception as err:
                    _LOGGER.debug("BLE write failed (attempt %d): %s", attempt + 1, err)
                    self._client = None
                    if attempt == 1:
                        _LOGGER.warning("MLB7 BLE write failed: %s", err)

    async def async_turn_on(self, **kwargs: Any) -> None:
        """Turn on or update color/brightness/effect."""
        payloads: list[bytes] = []

        if ATTR_RGB_COLOR in kwargs:
            r, g, b = kwargs[ATTR_RGB_COLOR]
            self._attr_rgb_color = (r, g, b)
            self._attr_effect = EFFECT_SOLID
            payloads.append(bytes([0x02, r & 0xFF, g & 0xFF, b & 0xFF]))

        if ATTR_EFFECT in kwargs:
            effect = kwargs[ATTR_EFFECT]
            if effect in EFFECT_MAP:
                self._attr_effect = effect
                payloads.append(bytes([0x04, EFFECT_MAP[effect]]))

        if ATTR_BRIGHTNESS in kwargs:
            bri = int(kwargs[ATTR_BRIGHTNESS]) & 0xFF
            self._attr_brightness = bri
            payloads.append(bytes([0x03, bri]))

        if not payloads:
            payloads.append(bytes([0x01, 0x01]))

        self._attr_is_on = True
        await self._send_commands(payloads)
        self.async_write_ha_state()

    async def async_turn_off(self, **kwargs: Any) -> None:
        """Turn off the light bar."""
        self._attr_is_on = False
        await self._send_commands([bytes([0x01, 0x00])])
        self.async_write_ha_state()

    async def async_set_pixel(self, index: int, rgb_color: list[int]) -> None:
        """Set an individual LED (0..31, or 255 for all)."""
        r, g, b = (int(c) & 0xFF for c in rgb_color)
        self._attr_is_on = True
        self._attr_effect = EFFECT_SOLID
        await self._send_commands([bytes([0x05, index & 0xFF, r, g, b])])
        self.async_write_ha_state()
