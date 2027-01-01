"""sensor.<key>_place for each person, and sensor.others_home."""
from __future__ import annotations

from homeassistant.components.sensor import SensorEntity, SensorStateClass
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers.dispatcher import async_dispatcher_connect
from homeassistant.helpers.restore_state import RestoreEntity
from homeassistant.util import dt as dt_util

from . import DOMAIN, SIGNAL_UPDATE


async def async_setup_platform(hass: HomeAssistant, config, async_add_entities, discovery_info=None):
    if discovery_info is None:
        return
    presence = hass.data[DOMAIN]
    entities = [PersonPlace(presence, p.key, p.name) for p in presence.settings.people]
    entities.append(OthersHome(presence))
    async_add_entities(entities)


def iso(value):
    return value.isoformat() if value else None


class _PresenceSensor(SensorEntity):
    _attr_should_poll = False

    def __init__(self, presence):
        self._presence = presence

    async def async_added_to_hass(self) -> None:
        self.async_on_remove(async_dispatcher_connect(self.hass, SIGNAL_UPDATE, self._update))

    @callback
    def _update(self) -> None:
        self.async_write_ha_state()


class PersonPlace(_PresenceSensor, RestoreEntity):
    """The room id they are in, "home" when no room is known, or "away"."""

    _attr_icon = "mdi:map-marker-account"

    def __init__(self, presence, key: str, name: str):
        super().__init__(presence)
        self._key = key
        self.entity_id = f"sensor.{key}_place"
        self._attr_unique_id = f"{DOMAIN}_{key}_place"
        self._attr_name = f"{name} place"

    async def async_added_to_hass(self) -> None:
        last = await self.async_get_last_state()
        if last is not None and last.state not in ("unknown", "unavailable"):
            since = dt_util.parse_datetime(last.attributes.get("room_since") or "")
            self._presence.restored_place[self._key] = (last.state, since)
        await super().async_added_to_hass()
        if self._presence.result is not None:
            self._presence.async_update()

    @property
    def _person(self):
        result = self._presence.result
        return result.people.get(self._key) if result else None

    @property
    def available(self) -> bool:
        return self._person is not None

    @property
    def native_value(self):
        person = self._person
        return person.place if person else None

    @property
    def extra_state_attributes(self):
        person = self._person
        if not person:
            return None
        return {"floor_id": person.floor_id, "room_since": iso(person.room_since), "source": person.source}


class OthersHome(_PresenceSensor):
    """Rooms that see someone nobody tracked accounts for, plus guests in with their own door code."""

    _attr_icon = "mdi:account-question"
    _attr_state_class = SensorStateClass.MEASUREMENT

    def __init__(self, presence):
        super().__init__(presence)
        self.entity_id = "sensor.others_home"
        self._attr_unique_id = f"{DOMAIN}_others_home"
        self._attr_name = "Others home"

    @property
    def available(self) -> bool:
        return self._presence.result is not None

    @property
    def native_value(self):
        result = self._presence.result
        return result.others_count if result else None

    @property
    def extra_state_attributes(self):
        result = self._presence.result
        if not result:
            return None
        return {
            "rooms": result.others_rooms,
            "guests": sorted(result.guests, key=lambda g: result.guests[g]),
            "guest_since": {g: iso(since) for g, since in result.guests.items()},
        }
