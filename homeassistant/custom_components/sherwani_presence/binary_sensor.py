"""binary_sensor.<key>_home for each person: on while they are home."""
from __future__ import annotations

from homeassistant.components.binary_sensor import BinarySensorDeviceClass, BinarySensorEntity
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers.dispatcher import async_dispatcher_connect
from homeassistant.helpers.restore_state import RestoreEntity
from homeassistant.util import dt as dt_util

from . import DOMAIN, SIGNAL_UPDATE


async def async_setup_platform(hass: HomeAssistant, config, async_add_entities, discovery_info=None):
    if discovery_info is None:
        return
    presence = hass.data[DOMAIN]
    async_add_entities([PersonHome(presence, p.key, p.name) for p in presence.settings.people])


def iso(value):
    return value.isoformat() if value else None


class PersonHome(BinarySensorEntity, RestoreEntity):
    _attr_should_poll = False
    _attr_device_class = BinarySensorDeviceClass.PRESENCE

    def __init__(self, presence, key: str, name: str):
        self._presence = presence
        self._key = key
        self.entity_id = f"binary_sensor.{key}_home"
        self._attr_unique_id = f"{DOMAIN}_{key}_home"
        self._attr_name = f"{name} home"

    async def async_added_to_hass(self) -> None:
        last = await self.async_get_last_state()
        if last is not None and last.state in ("on", "off"):
            since = dt_util.parse_datetime(last.attributes.get("since") or "")
            self._presence.restored_home[self._key] = (last.state == "on", since)
        self.async_on_remove(async_dispatcher_connect(self.hass, SIGNAL_UPDATE, self._update))
        if self._presence.result is not None:
            self._presence.async_update()

    @callback
    def _update(self) -> None:
        self.async_write_ha_state()

    @property
    def _person(self):
        result = self._presence.result
        return result.people.get(self._key) if result else None

    @property
    def available(self) -> bool:
        return self._person is not None

    @property
    def is_on(self):
        person = self._person
        return person.is_home if person else None

    @property
    def extra_state_attributes(self):
        person = self._person
        if not person:
            return None
        return {"since": iso(person.since), "by_door": person.by_door}
