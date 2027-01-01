"""Hearthside Presence: who is home and where, for the Hearthside app and its widgets.

Turned on by a `hearthside_presence:` line in configuration.yaml. Its rules' settings (people, devices,
lock names, presence sensors, timings) are in /config/hearthside_presence.yaml: after editing that file,
run the action `hearthside_presence.reload` (Developer tools > Actions). No restart is needed, except to
add or remove a person, which adds or removes their entities.

Entities, per person key in the settings:
- binary_sensor.<key>_home: on while they are home. Attributes: since, by_door.
- sensor.<key>_place: the app's room id, "home" when no room is known, or "away".
  Attributes: floor_id, room_since, source.
And sensor.others_home: how many rooms see someone nobody tracked accounts for, plus guests who came in
with their own door code, or with the code of someone who gives theirs out (code_given_out).
Attributes: rooms, guests, guest_since.

Events: hearthside_presence_front_door_unlocked, when someone opens the front door from outside with a
fingerprint or a code (door.py says how it tells which). Data: name (the person's name in the settings,
or the code's name in the Yale app), person (their key, or null: also for the code of someone who gives
theirs out), guest (a named code that is not one of the people), method ("fingerprint", "code" or null when not known), others (the key of every person but the one who came in)
and at. The alerts in hearthside_alerts.yaml turn it into a notification.
"""
from __future__ import annotations

import json
import logging
from datetime import datetime, timedelta, timezone
from pathlib import Path

import yaml

from homeassistant.const import EVENT_HOMEASSISTANT_STARTED
from homeassistant.core import CoreState, Event, HomeAssistant, ServiceCall, callback
from homeassistant.helpers.discovery import async_load_platform
from homeassistant.helpers.dispatcher import async_dispatcher_send
from homeassistant.helpers.event import (
    async_track_point_in_utc_time,
    async_track_state_change_event,
    async_track_time_interval,
)
from homeassistant.util import dt as dt_util

from .door import CODE, Unlocks, read_unlock
from .engine import Engine, EntityState, Layout, Settings, run_start

_LOGGER = logging.getLogger(__name__)

DOMAIN = "hearthside_presence"
SIGNAL_UPDATE = f"{DOMAIN}_update"
EVENT_UNLOCKED = f"{DOMAIN}_front_door_unlocked"
SETTINGS_FILE = "hearthside_presence.yaml"
PLATFORMS = ("binary_sensor", "sensor")


async def async_setup(hass: HomeAssistant, config: dict) -> bool:
    if DOMAIN not in config:
        return True
    presence = Presence(hass)
    await presence.async_load()
    hass.data[DOMAIN] = presence
    for platform in PLATFORMS:
        hass.async_create_task(async_load_platform(hass, platform, DOMAIN, {}, config))

    async def reload(call: ServiceCall) -> None:
        await presence.async_reload()

    hass.services.async_register(DOMAIN, "reload", reload)

    if hass.state is CoreState.running:
        await presence.async_start()
    else:
        async def started(_event: Event) -> None:
            await presence.async_start()

        hass.bus.async_listen_once(EVENT_HOMEASSISTANT_STARTED, started)
    return True


def _read_files(config_dir: str):
    with open(Path(config_dir) / SETTINGS_FILE, encoding="utf-8") as f:
        settings = yaml.safe_load(f) or {}
    with open(Path(__file__).parent / "layout.json", encoding="utf-8") as f:
        layout = json.load(f)
    return settings, layout


def _entity_state(state) -> EntityState | None:
    if state is None:
        return None
    return EntityState(state.state, state.last_changed, dict(state.attributes))


class Presence:
    """Feeds the engine Home Assistant's states and front-door events, and publishes its results."""

    def __init__(self, hass: HomeAssistant):
        self.hass = hass
        self.engine: Engine | None = None
        self.result = None
        self._unsubs: list = []
        self._wake = None
        # What each entity said before a restart, which resets every state's last_changed: kept until
        # it no longer matches, so "since" survives the restart. key -> (value, since)
        self.restored_home: dict = {}
        self.restored_place: dict = {}
        # When each input's current state really began, read from the recorder at startup, used while
        # that state lasts. entity_id -> (state, began)
        self.began: dict = {}
        self.unlocks = Unlocks()

    @property
    def settings(self) -> Settings:
        return self.engine.settings

    async def async_load(self) -> None:
        data, layout = await self.hass.async_add_executor_job(_read_files, self.hass.config.config_dir)
        settings = Settings.from_dict(data)
        if self.engine is None:
            self.engine = Engine(settings, Layout(layout))
        else:
            self.engine.reconfigure(settings, Layout(layout))

    async def async_reload(self) -> None:
        before = {p.key for p in self.settings.people}
        try:
            await self.async_load()
        except Exception as err:  # keep the last good settings
            _LOGGER.error("hearthside_presence.yaml was not loaded, keeping the last settings: %s", err)
            return
        if {p.key for p in self.settings.people} != before:
            _LOGGER.warning("People were added or removed: restart Home Assistant to add or remove their entities")
        self._listen()
        self.async_update()
        _LOGGER.info("Reloaded %s", SETTINGS_FILE)

    async def async_start(self) -> None:
        await self._load_door_history()
        await self._load_began()
        self._listen()
        # A safety net: everything that matters also wakes it at the right moment.
        async_track_time_interval(self.hass, self._woken, timedelta(seconds=60))
        self.async_update()

    def _listen(self) -> None:
        for unsub in self._unsubs:
            unsub()
        self._unsubs = [async_track_state_change_event(self.hass, sorted(self.settings.inputs()), self._changed)]

    @callback
    def _changed(self, event: Event) -> None:
        new, old = event.data.get("new_state"), event.data.get("old_state")
        if new is None:
            return
        if old is not None and old.state == new.state:
            return  # only an attribute moved
        self.began.pop(new.entity_id, None)
        if new.entity_id == self.settings.lock_operator:
            unlock = self._read_unlock(new)
            self.engine.door_event(new.state, new.attributes.get("method"), new.last_changed,
                                   with_code=unlock is not None and unlock[1] == CODE)
            # Coming back after a restart or an outage, the sensor shows the last activity again.
            if unlock is not None and old is not None and old.state not in ("unavailable", "unknown"):
                self._tell_unlock(new.state, *unlock)
        self.async_update()

    def _read_unlock(self, new):
        """(unlocked, method, at, activity_id) when the operator sensor says someone worked the keypad
        from outside, with the method (FINGERPRINT, CODE or None) from the Yale activity or the
        sensor's picture; None for anything else."""
        if new.attributes.get("method") != "keypad":
            return None
        name = new.state
        if not name.strip() or name.casefold() == self.settings.locked_from_outside.casefold():
            return None
        at, action, activity_id = new.last_changed, None, None
        activity = self._yale_activity(new.entity_id)
        if activity is not None and getattr(activity, "operated_by", None) == name:
            action = getattr(activity, "action", None)
            activity_id = getattr(activity, "activity_id", None)
            started = getattr(activity, "activity_start_time", None)
            if isinstance(started, datetime):
                # Yale's times are naive local ones (datetime.fromtimestamp): timestamp() reads them back.
                at = datetime.fromtimestamp(started.timestamp(), tz=timezone.utc)
        unlocked, method = read_unlock(action, new.attributes.get("entity_picture"))
        return unlocked, method, at, activity_id

    @callback
    def _tell_unlock(self, name: str, unlocked: bool, method, at: datetime, activity_id) -> None:
        """Fires EVENT_UNLOCKED for someone who opened the door from outside, once per unlock."""
        s = self.settings
        if not unlocked or not self.unlocks.is_new(name, at, dt_util.utcnow(), activity_id):
            return
        person = next((p for p in s.people if p.lock_name == name), None)
        code_guest = person is not None and person.code_given_out and method == CODE
        if code_guest:
            # Their code is someone else's way in: told to everyone, them too, as an unnamed code.
            name, person = person.code_guest, None
        self.hass.bus.async_fire(EVENT_UNLOCKED, {
            "name": person.name if person else name,
            "person": person.key if person else None,
            "guest": person is None and not code_guest and name not in s.not_guests,
            "method": method,
            "others": [p.key for p in s.people if p is not person],
            "at": at.isoformat(),
        })

    def _yale_activity(self, entity_id: str):
        """The Yale integration's latest lock activity for the lock behind `entity_id`, which has the
        action Home Assistant doesn't show ("finger_unlock", "pin_unlock"); None when it can't be read.
        This reaches into the Yale integration (its config entry's runtime_data, a yalexs YaleXSData):
        should a Home Assistant update move it, the picture is read instead (door.py)."""
        try:
            from homeassistant.helpers import device_registry as dr
            from homeassistant.helpers import entity_registry as er
            from yalexs.activity import ActivityType

            entry = er.async_get(self.hass).async_get(entity_id)
            if entry is None or entry.device_id is None or entry.config_entry_id is None:
                return None
            config_entry = self.hass.config_entries.async_get_entry(entry.config_entry_id)
            device = dr.async_get(self.hass).async_get(entry.device_id)
            stream = getattr(getattr(config_entry, "runtime_data", None), "activity_stream", None)
            if config_entry is None or device is None or stream is None:
                return None
            for domain, yale_id in device.identifiers:
                if domain == config_entry.domain:
                    return stream.get_latest_device_activity(yale_id, {ActivityType.LOCK_OPERATION})
        except Exception as err:  # never let this stop who's home being worked out
            _LOGGER.debug("Could not read the Yale activity for %s: %s", entity_id, err)
        return None

    async def _load_door_history(self) -> None:
        """Reads who opened the front door from outside, and when it was locked from outside, over the
        last few days, so a restart doesn't forget someone just in or a guest still here."""
        try:
            from homeassistant.components.recorder import get_instance, history
        except ImportError:
            return
        start = dt_util.utcnow() - timedelta(seconds=self.settings.timings.look_back)
        entity_id = self.settings.lock_operator
        try:
            rows = await get_instance(self.hass).async_add_executor_job(
                history.state_changes_during_period, self.hass, start, None, entity_id, False)
        except Exception as err:
            _LOGGER.warning("Could not read the front door's history: %s", err)
            return
        for state in rows.get(entity_id, []):
            self.engine.door_event(state.state, state.attributes.get("method"), state.last_changed)

    async def _load_began(self) -> None:
        """Finds when each input's current state really began, since a restart gives every state a new
        last_changed: without this, a phone Bluetooth lost an hour ago would count as just lost, and its
        owner as still home for another two minutes on the strength of a door unlock this morning."""
        try:
            from homeassistant.components.recorder import get_instance, history
        except ImportError:
            return
        start = dt_util.utcnow() - timedelta(seconds=self.settings.timings.look_back)
        entity_ids = sorted(self.settings.inputs())
        try:
            rows = await get_instance(self.hass).async_add_executor_job(
                lambda: history.get_significant_states(
                    self.hass, start, None, entity_ids,
                    significant_changes_only=False, minimal_response=False, no_attributes=True))
        except Exception as err:
            _LOGGER.warning("Could not read when the inputs last changed: %s", err)
            return
        for entity_id, states in rows.items():
            live = self.hass.states.get(entity_id)
            if live is None:
                continue
            began = run_start([(st.state, st.last_changed) for st in states], live.state)
            if began and began < live.last_changed:
                self.began[entity_id] = (live.state, began)

    def get(self, entity_id: str) -> EntityState | None:
        """An entity's state, with when it really began if that is known from before a restart."""
        state = _entity_state(self.hass.states.get(entity_id))
        began = self.began.get(entity_id)
        if state is not None and began and began[0] == state.state and began[1] < state.last_changed:
            state = EntityState(state.state, began[1], state.attributes)
        return state

    @callback
    def async_update(self) -> None:
        now = dt_util.utcnow()
        get = self.get
        self.result, wake = self.engine.update(get, now)
        self._keep_restored_times()
        async_dispatcher_send(self.hass, SIGNAL_UPDATE)
        if self._wake:
            self._wake()
            self._wake = None
        if wake:
            self._wake = async_track_point_in_utc_time(self.hass, self._woken, wake)

    def _keep_restored_times(self) -> None:
        for key, person in self.result.people.items():
            if key in self.restored_home:
                was_home, since = self.restored_home[key]
                if was_home != person.is_home:
                    del self.restored_home[key]
                elif since and (person.since is None or since < person.since):
                    person.since = since
            if key in self.restored_place:
                place, since = self.restored_place[key]
                if place != person.place:
                    del self.restored_place[key]
                elif since and (person.room_since is None or since < person.room_since):
                    person.room_since = since

    @callback
    def _woken(self, _now) -> None:
        self.async_update()
