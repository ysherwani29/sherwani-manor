"""binary_sensor.hearthside_voice_exposed, "Voice exposure problem": on when the front door lock or the
alarm panel (any lock.* or alarm_control_panel.*) is exposed to Assist, or anything else that acts
and comes from the same integration as one: the alarm panel's switches (force arm, entry delay), its
scenes (a scene can turn the alarm off), its speaker. Their sensors, which only report (doors,
windows, leaks), may be exposed.

Exposure is for all of Assist at once: an exposed lock would unlock for anyone at any speaker, with no
code and no question, through Home Assistant's own sentences, which this integration can't stop. So
the house's rule is that they are never exposed, and this checks it: at startup, whenever the entity
registry or Assist's exposure settings change, and every 10 minutes. Attribute `entities`: the ids
found exposed. The app shows it as an alert on Home. Unavailable when the exposure settings can't be
read.
"""
from __future__ import annotations

import logging
from datetime import timedelta

from homeassistant.components.binary_sensor import BinarySensorDeviceClass, BinarySensorEntity
from homeassistant.const import EVENT_HOMEASSISTANT_STARTED
from homeassistant.core import CoreState, Event, HomeAssistant, callback
from homeassistant.helpers import entity_registry as er
from homeassistant.helpers.event import async_track_time_interval

from .intents import DOMAIN
from .words import GUARDED_DOMAINS

_LOGGER = logging.getLogger(__name__)

ASSISTANT = "conversation"   # Assist, as Home Assistant's exposure settings name it
EVERY = timedelta(minutes=10)


async def async_setup_platform(hass: HomeAssistant, config, async_add_entities, discovery_info=None):
    if discovery_info is None:
        return
    async_add_entities([ExposureProblem()])


# What only reports: exposed from a lock's or the alarm's integration, these are fine.
REPORTING_DOMAINS = ("binary_sensor", "sensor", "event")


def exposed_guarded(hass: HomeAssistant) -> list[str] | None:
    """The locks and alarm panels exposed to Assist, and whatever acts from the same integration (config
    entry) as one, or None when that can't be told."""
    try:
        from homeassistant.components.homeassistant.const import DATA_EXPOSED_ENTITIES
        from homeassistant.components.homeassistant.exposed_entities import async_should_expose
    except ImportError:
        return None
    if DATA_EXPOSED_ENTITIES not in hass.data:
        return None
    ids = {state.entity_id for state in hass.states.async_all(GUARDED_DOMAINS)}
    registry = er.async_get(hass).entities.values()
    ids |= {entry.entity_id for entry in registry if entry.domain in GUARDED_DOMAINS}
    guarded_entries = {entry.config_entry_id for entry in registry
                       if entry.domain in GUARDED_DOMAINS and entry.config_entry_id}
    ids |= {entry.entity_id for entry in registry
            if entry.config_entry_id in guarded_entries and entry.domain not in REPORTING_DOMAINS}
    return sorted(entity_id for entity_id in ids if async_should_expose(hass, ASSISTANT, entity_id))


class ExposureProblem(BinarySensorEntity):
    _attr_should_poll = False
    _attr_device_class = BinarySensorDeviceClass.PROBLEM
    _attr_name = "Voice exposure problem"
    _attr_unique_id = f"{DOMAIN}_exposed"
    _attr_icon = "mdi:shield-lock-open"

    def __init__(self) -> None:
        self.entity_id = f"binary_sensor.{DOMAIN}_exposed"
        self._found: list[str] | None = None

    async def async_added_to_hass(self) -> None:
        hass = self.hass
        self.async_on_remove(hass.bus.async_listen(er.EVENT_ENTITY_REGISTRY_UPDATED, self._check_event))
        self.async_on_remove(async_track_time_interval(hass, self._check_now, EVERY, cancel_on_shutdown=True))
        try:
            from homeassistant.components.homeassistant.exposed_entities import async_listen_entity_updates

            self.async_on_remove(async_listen_entity_updates(hass, ASSISTANT, self._check))
        except (ImportError, KeyError) as err:
            _LOGGER.warning("Can't follow Assist's exposure settings (%s); checking every 10 minutes", err)
        if hass.state is not CoreState.running:
            self.async_on_remove(hass.bus.async_listen_once(EVENT_HOMEASSISTANT_STARTED, self._check_event))
        self._check(write=False)

    @callback
    def _check_event(self, _event: Event) -> None:
        self._check()

    @callback
    def _check_now(self, _now) -> None:
        self._check()

    @callback
    def _check(self, write: bool = True) -> None:
        found = exposed_guarded(self.hass)
        if found and found != self._found:
            _LOGGER.error("Exposed to Assist, so any speaker (or Claude) could reach the front door or the alarm with no check: %s. "
                          "Settings > Voice assistants > Expose: take them out.", ", ".join(found))
        self._found = found
        if write:
            self.async_write_ha_state()

    @property
    def available(self) -> bool:
        return self._found is not None

    @property
    def is_on(self) -> bool | None:
        return None if self._found is None else bool(self._found)

    @property
    def extra_state_attributes(self):
        return {"entities": list(self._found or [])}
