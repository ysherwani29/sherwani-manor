"""The house's own intents. Each one answers with one short sentence and a mark for the app (the
contract is in this integration's __init__.py and homeassistant/README.md).

Only these services are ever called, each on the entity the settings name:
lock.lock, alarm_control_panel.alarm_arm_home / alarm_arm_away, switch.turn_on / turn_off (the arming
switches), cover.open_cover / close_cover / set_cover_position, scene.turn_on / script.turn_on (a
routine that passed the guard below), button.press (the cat's snack), weather.get_forecasts (which
only reads), and media_player.unjoin / join / play_media / media_play on the speakers the settings
name. A test reads this file and fails on any other.

Music is searched on Spotify itself, with the account Home Assistant's Spotify integration signed in
to: no speaker in the house can search.
"""
from __future__ import annotations

import asyncio
import logging
import re
from dataclasses import dataclass, field
from datetime import date, timedelta

import aiohttp

from homeassistant.config_entries import ConfigEntryState
from homeassistant.const import EVENT_LOGBOOK_ENTRY, STATE_UNAVAILABLE, STATE_UNKNOWN
from homeassistant.core import Context, HomeAssistant, State
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers import area_registry as ar
from homeassistant.helpers import device_registry as dr
from homeassistant.helpers import entity_registry as er
from homeassistant.helpers import intent
from homeassistant.helpers.aiohttp_client import async_get_clientsession
from homeassistant.util import dt as dt_util

from .words import (
    EVERYONE,
    EVERYWHERE,
    GUARDED_DOMAINS,
    HERE,
    RESUME,
    MusicAsk,
    Person,
    Settings,
    blinds_choice,
    blinds_speech,
    days_ahead,
    forecast_speech,
    artist_songs,
    is_are,
    music_choice,
    music_speech,
    normalize,
    now_speech,
    pick_music,
    read_music,
    spoken_list,
    split_room,
    spotify_query,
)

_LOGGER = logging.getLogger(__name__)

DOMAIN = "hearthside_voice"
# The key of the mark in the speech's extra_data.
DOMAIN_MARK = "hearthside"
OPENING_CLASSES = {"door", "window", "opening", "garage_door"}
MISSING = (None, STATE_UNAVAILABLE, STATE_UNKNOWN)


@dataclass
class Reply:
    """What an intent says, and the mark the app reads (only the contract's keys)."""

    speech: str
    answer: bool = False                  # query_answer; otherwise action_done
    action: str | None = None
    card: str | None = None
    room: str | None = None
    undo: dict[str, int] | None = None
    choices: list[dict] | None = None
    done: list[tuple[str, str]] = field(default_factory=list)    # (name, entity id) acted on
    failed: list[tuple[str, str]] = field(default_factory=list)

    def mark(self) -> dict:
        mark = {"action": self.action, "card": self.card, "room": self.room, "undo": self.undo,
                "choices": self.choices}
        return {key: value for key, value in mark.items() if value is not None}


def _targets(items: list[tuple[str, str]]) -> list[intent.IntentResponseTarget]:
    return [intent.IntentResponseTarget(type=intent.IntentResponseTargetType.ENTITY, name=name, id=entity_id)
            for name, entity_id in items]


class HearthsideIntent(intent.IntentHandler):
    """The common part: the reply's speech, mark and targets, and the Activity line for a speaker."""

    intent_type = ""
    description = ""

    def __init__(self, voice) -> None:
        self.voice = voice

    async def async_handle(self, intent_obj: intent.Intent) -> intent.IntentResponse:
        settings: Settings | None = self.voice.settings
        ask = None
        if settings is None:
            reply = Reply(f"Voice is not set up: {self.voice.problem}")
        else:
            ask = Ask(intent_obj, settings)
            reply = await self.async_reply(intent_obj, settings, ask)
        response = intent_obj.create_response()
        response.response_type = (intent.IntentResponseType.QUERY_ANSWER if reply.answer
                                  else intent.IntentResponseType.ACTION_DONE)
        response.async_set_speech(reply.speech, extra_data={DOMAIN_MARK: reply.mark()})
        response.async_set_results(success_results=_targets(reply.done), failed_results=_targets(reply.failed))
        if reply.answer:
            response.async_set_states(matched_states=_answered_from(intent_obj.hass, ask))
        _log_speaker(intent_obj, reply.speech)
        return response

    async def async_reply(self, intent_obj: intent.Intent, settings: Settings, ask: "Ask") -> Reply:
        raise NotImplementedError


def _answered_from(hass: HomeAssistant, ask: "Ask | None") -> list[State]:
    """The states an answer was read from. Home Assistant 2026.12 hands a question to the assistant's
    language model when the local answer has no matched states ("an answer about no entities"), so an
    answer always has at least one: what it read, else voice's own exposure sensor."""
    states = list(ask.read.values()) if ask is not None else []
    if not states and (own := hass.states.get(f"binary_sensor.{DOMAIN}_exposed")) is not None:
        states = [own]
    return states


def _log_speaker(intent_obj: intent.Intent, speech: str) -> None:
    """What a speaker was asked goes to the logbook (the app's Activity). The app's own requests don't:
    they come with no device."""
    if not intent_obj.device_id and not intent_obj.satellite_id:
        return
    hass = intent_obj.hass
    area = _speaker_area(intent_obj)
    where = area.name if area else _speaker_name(hass, intent_obj.device_id) or "Speaker"
    said = (intent_obj.text_input or "").strip()
    entry = {"name": "Voice", "message": f"{where}: {said} \u2014 {speech}", "domain": DOMAIN}
    # The app's Activity asks the logbook by entity: an entry with the speaker's assist_satellite
    # entity reaches it.
    if intent_obj.satellite_id:
        entry["entity_id"] = intent_obj.satellite_id
    # The same event logbook.log fires (logbook.async_log_entry), without loading the logbook here.
    hass.bus.async_fire(EVENT_LOGBOOK_ENTRY, entry, context=intent_obj.context)


def _speaker_name(hass: HomeAssistant, device_id: str | None) -> str | None:
    device = dr.async_get(hass).async_get(device_id) if device_id else None
    return (device.name_by_user or device.name) if device else None


def _speaker_area(intent_obj: intent.Intent) -> ar.AreaEntry | None:
    """The area of the speaker the sentence came from: the satellite entity's own area, else its device's."""
    hass = intent_obj.hass
    areas = ar.async_get(hass)
    preferred = (intent_obj.slots.get("preferred_area_id") or {}).get("value")
    if preferred and (area := areas.async_get_area(preferred)):
        return area
    device_id = intent_obj.device_id
    if intent_obj.satellite_id and (entry := er.async_get(hass).async_get(intent_obj.satellite_id)):
        if entry.area_id and (area := areas.async_get_area(entry.area_id)):
            return area
        device_id = device_id or entry.device_id
    device = dr.async_get(hass).async_get(device_id) if device_id else None
    if device and device.area_id:
        return areas.async_get_area(device.area_id)
    return None


class Ask:
    """Reads what the house says, for one request."""

    def __init__(self, intent_obj: intent.Intent, settings: Settings):
        self.intent = intent_obj
        self.hass: HomeAssistant = intent_obj.hass
        self.settings = settings
        # Every state read to answer, by entity id: an answer hands them to Home Assistant as its
        # matched states (see HearthsideIntent.async_handle).
        self.read: dict[str, State] = {}

    def state(self, entity_id: str) -> State | None:
        state = self.hass.states.get(entity_id)
        if state is not None:
            self.read.setdefault(entity_id, state)
        return None if state is None or state.state in MISSING else state

    def slot(self, name: str):
        return (self.intent.slots.get(name) or {}).get("value")

    def slot_text(self, name: str) -> str | None:
        slot = self.intent.slots.get(name) or {}
        return slot.get("text") or slot.get("value")

    @property
    def context(self) -> Context:
        return self.intent.context

    async def call(self, domain: str, service: str, entity_ids: str | list[str], **data) -> None:
        await self.hass.services.async_call(domain, service, {"entity_id": entity_ids, **data},
                                            blocking=True, context=self.context)

    async def forecast(self, entity_id: str) -> list[dict]:
        """The weather entity's daily forecast, today first. Reading it changes nothing."""
        response = await self.hass.services.async_call(
            "weather", "get_forecasts", {"entity_id": entity_id, "type": "daily"},
            blocking=True, context=self.context, return_response=True)
        return list(((response or {}).get(entity_id) or {}).get("forecast") or [])

    # ---- The person asking, and where "here" is ----

    def caller(self) -> Person | None:
        """The person whose Home Assistant user is asking (from the app); None from a speaker."""
        user_id = self.context.user_id if self.context else None
        if not user_id:
            return None
        for person in self.settings.people:
            state = self.hass.states.get(person.person)
            if state is not None and state.attributes.get("user_id") == user_id:
                return person
        return None

    def here(self) -> str | None:
        """The app room id of "here": the speaker's area, or the room the person asking is in."""
        if self.intent.device_id or self.intent.satellite_id or self.slot("preferred_area_id"):
            area = _speaker_area(self.intent)
            if area is None:
                return None
            if area.id in self.settings.rooms:
                return area.id
            for name in (area.name, *sorted(area.aliases or ())):
                if room := self.settings.resolve_room(name):
                    return room
            return None
        person = self.caller()
        if person is None:
            return None
        place = self.state(f"sensor.{person.key}_place")
        return place.state if place is not None and place.state in self.settings.rooms else None

    # ---- The front door and what is open ----

    def door_open(self) -> bool | None:
        contact = self.state(self.settings.door_contact)
        return None if contact is None else contact.state == "on"

    def openings(self) -> list[str]:
        """The doors and windows open now, by name: the front door first, then the alarm's zones that
        are doors, windows or hatches, in zone order."""
        s = self.settings
        found = []
        door_open = self.door_open()
        if door_open:
            found.append("Front door")
        zones = []
        for state in self.hass.states.async_all("binary_sensor"):
            object_id = state.entity_id.split(".", 1)[1]
            if not object_id.startswith("zone") or "_" not in object_id:
                continue
            number = object_id[4:].split("_", 1)[0]
            if not number.isdigit():
                continue
            # The alarm's own zone on the front door is the same door: named once, from the lock's
            # sensor, unless that sensor can't be read.
            if state.entity_id == s.door_zone and door_open is not None:
                continue
            device_class = state.attributes.get("device_class")
            if device_class is None:
                is_opening = any(word in object_id for word in ("door", "window", "hatch")) and not any(
                    word in object_id for word in ("glass", "break", "motion", "smoke", "flood"))
            else:
                is_opening = device_class in OPENING_CLASSES
            if is_opening:
                self.read.setdefault(state.entity_id, state)
            if is_opening and state.state == "on":
                zones.append((int(number), state.name))
        return found + [name for _, name in sorted(zones)]


# ---- The front door ----


def _lock_word(ask: Ask) -> str | None:
    lock = ask.state(ask.settings.lock)
    if lock is None:
        return None
    return {"locked": "locked", "unlocked": "unlocked", "locking": "locking", "unlocking": "unlocking",
            "jammed": "jammed", "open": "open", "opening": "opening"}.get(lock.state, lock.state)


class DoorStatus(HearthsideIntent):
    intent_type = "HearthsideDoorStatus"
    description = "Says whether the front door is locked, and whether it is open."

    async def async_reply(self, intent_obj, settings, ask):
        lock = _lock_word(ask)
        door = ask.door_open()
        if lock is None:
            speech = {True: "The front door is open. I can't reach its lock.",
                      False: "The front door is closed. I can't reach its lock.",
                      None: "I can't reach the front door."}[door]
        elif door is None:
            speech = f"The front door is {lock}."
        else:
            speech = f"The front door is {lock} and {'open' if door else 'closed'}."
        return Reply(speech, answer=True, card="front_door")


class LockDoor(HearthsideIntent):
    intent_type = "HearthsideLockDoor"
    description = "Locks the front door. (Voice can lock it, never unlock it.)"

    async def async_reply(self, intent_obj, settings, ask):
        lock = ask.state(settings.lock)
        if lock is None:
            return Reply("I can't reach the front door lock.", card="front_door")
        if ask.door_open():
            return Reply("The front door is open. Close it first.", card="front_door")
        name = "Front Door"
        if lock.state == "locked":
            return Reply("The front door is already locked.", answer=True, card="front_door")
        try:
            await ask.call("lock", "lock", settings.lock)
        except HomeAssistantError as err:
            _LOGGER.warning("Voice could not lock the front door: %s", err)
            return Reply("I couldn't lock the front door.", card="front_door", failed=[(name, settings.lock)])
        return Reply("Locking the front door.", card="front_door", done=[(name, settings.lock)])


class UnlockDoor(HearthsideIntent):
    intent_type = "HearthsideUnlockDoor"
    description = "Never unlocks the front door: says to use the app, which asks for Face ID."

    async def async_reply(self, intent_obj, settings, ask):
        return Reply("Use the app to unlock the front door.", action="unlock_front_door", card="front_door")


class ShowCamera(HearthsideIntent):
    intent_type = "HearthsideShowCamera"
    description = "Asks the app to show the front door camera; a speaker can't."

    async def async_reply(self, intent_obj, settings, ask):
        return Reply("I can't show video here.", action="front_camera")


# ---- People ----


def _where(ask: Ask, person: Person) -> str:
    home = ask.state(f"binary_sensor.{person.key}_home")
    place = ask.state(f"sensor.{person.key}_place")
    if home is None and place is None:
        return f"I don't know where {person.name} is."
    if (home is not None and home.state == "off") or (place is not None and place.state == "away"):
        return f"{person.name} is away."
    if place is not None and place.state in ask.settings.rooms:
        room = ask.settings.room_name(place.state)
        return f"{person.name} is {'on' if place.state == 'hall_3' else 'in'} the {room}."
    return f"{person.name} is home."


def _whos_home(ask: Ask) -> str:
    people = ask.settings.people
    lines = [_where(ask, person) for person in people]
    others = ask.state("sensor.others_home")
    try:
        count = int(float(others.state)) if others is not None else 0
    except ValueError:
        count = 0
    guests = [str(g) for g in (others.attributes.get("guests") or [])] if others is not None else []
    if count == 0 and all(line.endswith(" is away.") for line in lines):
        return "Everyone is out."
    if guests:
        lines.append(f"{spoken_list(guests)} {is_are(guests)} here too.")
        count -= len(guests)
    if count == 1:
        lines.append("Someone else is home too.")
    elif count > 1:
        lines.append(f"{count} others are home too.")
    return " ".join(lines)


class WhosHome(HearthsideIntent):
    intent_type = "HearthsideWhosHome"
    description = "Says who is home, and in which room."

    async def async_reply(self, intent_obj, settings, ask):
        return Reply(_whos_home(ask), answer=True, card="people")


class WhereIs(HearthsideIntent):
    intent_type = "HearthsideWhereIs"
    description = "Says where one person is."

    async def async_reply(self, intent_obj, settings, ask):
        said = ask.slot_text("person") or ""
        if normalize(said) in EVERYONE:
            return Reply(_whos_home(ask), answer=True, card="people")
        person = settings.resolve_person(said)
        if person is None:
            return Reply(f"I don't know who {said.strip() or 'that'} is.", answer=True)
        return Reply(_where(ask, person), answer=True, card="people")


# ---- The blinds ----


def _position_of(state: State) -> int | None:
    position = state.attributes.get("current_position")
    if isinstance(position, (int, float)):
        return max(0, min(100, int(position)))
    return {"open": 100, "closed": 0}.get(state.state)


class Blinds(HearthsideIntent):
    intent_type = "HearthsideBlinds"
    description = "Opens, closes or sets the blinds of a room, of every room, or of the room you are in."

    async def async_reply(self, intent_obj, settings, ask):
        position = ask.slot("position")
        if ask.slot("half"):
            position = 50
        move = ask.slot("move")
        if position is None:
            position = 100 if move == "open" else 0
        position = max(0, min(100, int(float(position))))
        verb = "Opening" if position == 100 else "Closing" if position == 0 else "Setting"

        said_room = ask.slot_text("room")
        everywhere = ask.slot("scope") == "all" or (said_room is not None and normalize(said_room) in EVERYWHERE)
        lead = ""
        if everywhere:
            room = None
        elif said_room is None or normalize(said_room) in HERE:
            room = ask.here()
        else:
            room = settings.resolve_room(said_room)
            if room is None:
                lead = f"I don't know a room called {said_room.strip()}. "
            elif room not in settings.blinds:
                lead = f"The {settings.room_name(room)} has no blinds. "
        if not everywhere and (room is None or room not in settings.blinds):
            choices = [blinds_choice(position, settings.room_name(r)) for r in settings.rooms_with_blinds()]
            return Reply(f"{lead}Which blinds?", answer=True, card="shades", choices=choices)

        covers = [c for r in settings.blinds for c in settings.blinds[r]] if everywhere else settings.blinds[room]
        states = [s for c in covers if (s := ask.state(c)) is not None]
        room_name = None if everywhere else settings.room_name(room)
        if not states:
            where = f"the {room_name} blinds" if room_name else "the blinds"
            return Reply(f"I can't reach {where}.", card="shades", room=room)
        undo = {s.entity_id: p for s in states if (p := _position_of(s)) is not None}
        ids = [s.entity_id for s in states]
        try:
            if position == 100:
                await ask.call("cover", "open_cover", ids)
            elif position == 0:
                await ask.call("cover", "close_cover", ids)
            else:
                await ask.call("cover", "set_cover_position", ids, position=position)
        except HomeAssistantError as err:
            _LOGGER.warning("Voice could not move the blinds %s: %s", ids, err)
            return Reply("I couldn't move the blinds.", card="shades", room=room,
                         failed=[(s.name, s.entity_id) for s in states])
        return Reply(blinds_speech(verb, position, len(states), room_name), card="shades", room=room,
                     undo=undo, done=[(s.name, s.entity_id) for s in states])


# ---- The house and the alarm ----


class HouseCheck(HearthsideIntent):
    intent_type = "HearthsideHouseCheck"
    description = "Says which doors and windows are open, and whether the front door is locked."

    async def async_reply(self, intent_obj, settings, ask):
        open_now = ask.openings()
        lock = _lock_word(ask)
        lock_line = f"The front door is {lock}." if lock else "I can't reach the front door lock."
        if not open_now:
            return Reply(f"Everything is closed. {lock_line}", answer=True, card="house_check")
        return Reply(f"{spoken_list(open_now)} {is_are(open_now)} open. {lock_line}", answer=True,
                     card="house_check")


class Arm(HearthsideIntent):
    intent_type = "HearthsideArm"
    description = "Arms the alarm, Home or Away, when everything is closed. (Voice never turns it off.)"

    async def async_reply(self, intent_obj, settings, ask):
        mode = "away" if ask.slot("mode") == "away" else "home"
        word = mode.title()
        panel = ask.state(settings.panel)
        if panel is None:
            return Reply("I can't reach the alarm.")
        if panel.state.startswith("armed_"):
            return Reply("The alarm is already on.", answer=True)
        if panel.state == "arming":
            return Reply("The alarm is already arming.", answer=True)
        if panel.state in ("pending", "triggered"):
            return Reply("The alarm is going off. Use the app.", answer=True)
        open_now = ask.openings()
        bypass = ask.state(settings.auto_bypass)
        if open_now and (bypass is None or bypass.state != "on"):
            return Reply(f"{spoken_list(open_now)} {is_are(open_now)} open. Close it or arm from the app.",
                         action=f"arm_{mode}", card="house_check")
        try:
            for switch, on in settings.arming_switches.items():
                if self.voice.hass.states.get(switch) is None:
                    _LOGGER.warning("Voice is arming without %s: it does not exist", switch)
                    continue
                if on:
                    await ask.call("switch", "turn_on", switch)
                else:
                    await ask.call("switch", "turn_off", switch)
            if mode == "away":
                await ask.call("alarm_control_panel", "alarm_arm_away", settings.panel)
            else:
                await ask.call("alarm_control_panel", "alarm_arm_home", settings.panel)
        except HomeAssistantError as err:
            _LOGGER.warning("Voice could not arm the alarm: %s", err)
            return Reply("I couldn't arm the alarm.", failed=[("Alarm", settings.panel)])
        speech = f"Arming {word}."
        if open_now:
            speech += f" {spoken_list(open_now)} {is_are(open_now)} open: the panel will skip {'it' if len(open_now) == 1 else 'them'}."
        return Reply(speech, done=[("Alarm", settings.panel)])


class AlarmOff(HearthsideIntent):
    intent_type = "HearthsideAlarmOff"
    description = "Never turns the alarm off: says to use the app, which asks for Face ID or the code."

    async def async_reply(self, intent_obj, settings, ask):
        return Reply("Use the app to turn the alarm off.", action="alarm_off")


# ---- Routines ----


def routine_touches_guarded(hass: HomeAssistant, entity_id: str, seen: set[str] | None = None) -> bool:
    """True when a scene or script refers to a lock or an alarm panel, directly, through a device, or
    through another scene or script it runs. Such a routine could unlock the door or turn the alarm
    off, so voice does not run it. When a script can't be read, it counts as touching them."""
    seen = set() if seen is None else seen
    if entity_id in seen:
        return False
    seen.add(entity_id)
    domain = entity_id.split(".", 1)[0]
    if domain in GUARDED_DOMAINS:
        return True
    if domain == "scene":
        state = hass.states.get(entity_id)
        entities = list((state.attributes.get("entity_id") or []) if state else [])
        devices: list[str] = []
    elif domain == "script":
        try:
            from homeassistant.components.script import devices_in_script, entities_in_script

            entities = entities_in_script(hass, entity_id)
            devices = devices_in_script(hass, entity_id)
        except Exception:  # an update moved them: be safe
            _LOGGER.warning("Could not read what %s does; voice won't run it", entity_id)
            return True
    else:
        return False
    registry = er.async_get(hass)
    for device_id in devices:
        if any(entry.domain in GUARDED_DOMAINS for entry in er.async_entries_for_device(registry, device_id)):
            return True
    return any(routine_touches_guarded(hass, other, seen) for other in entities
               if other.split(".", 1)[0] in (*GUARDED_DOMAINS, "scene", "script"))


class Routine(HearthsideIntent):
    intent_type = "HearthsideRoutine"
    description = "Runs one of the house's routines (a scene or a script) by name."

    async def async_reply(self, intent_obj, settings, ask):
        said = ask.slot("routine") or ask.slot_text("routine") or ""
        routine = settings.resolve_routine(said)
        if routine is None:
            return Reply(f"I don't know a routine called {said}.")
        if ask.hass.states.get(routine.entity) is None:
            return Reply(f"I can't find {routine.name}.")
        if routine_touches_guarded(ask.hass, routine.entity):
            return Reply(f"{routine.name} works the front door lock or the alarm, so run it from the app.")
        domain = routine.entity.split(".", 1)[0]
        try:
            if domain == "scene":
                await ask.call("scene", "turn_on", routine.entity)
            else:
                await ask.call("script", "turn_on", routine.entity)
        except HomeAssistantError as err:
            _LOGGER.warning("Voice could not run %s: %s", routine.entity, err)
            return Reply(f"I couldn't run {routine.name}.", failed=[(routine.name, routine.entity)])
        return Reply(f"Running {routine.name}.", done=[(routine.name, routine.entity)])


# ---- The pets ----


class PetSnack(HearthsideIntent):
    intent_type = "HearthsidePetSnack"
    description = "Gives the cat a snack from the feeder."

    async def async_reply(self, intent_obj, settings, ask):
        # A button's state is when it was last pressed: "unknown" until the first press.
        button = ask.hass.states.get(settings.snack)
        if button is None or button.state == STATE_UNAVAILABLE:
            return Reply("I can't reach the feeder.", card="pets")
        try:
            await ask.call("button", "press", settings.snack)
        except HomeAssistantError as err:
            _LOGGER.warning("Voice could not give the cat a snack: %s", err)
            return Reply("I couldn't reach the feeder.", card="pets", failed=[("Feeder", settings.snack)])
        return Reply("Giving the cat a snack.", card="pets", done=[("Feeder", settings.snack)])


class Litter(HearthsideIntent):
    intent_type = "HearthsideLitter"
    description = "Says how full the litter box's drawer is."

    async def async_reply(self, intent_obj, settings, ask):
        drawer = ask.state(settings.litter_drawer)
        try:
            percent = round(float(drawer.state)) if drawer is not None else None
        except ValueError:
            percent = None
        if percent is None:
            return Reply("I can't tell how full the litter box is.", answer=True, card="pets")
        return Reply(f"The litter box drawer is {percent}% full.", answer=True, card="pets")


# ---- The weather ----


class Weather(HearthsideIntent):
    intent_type = "HearthsideWeather"
    description = "Says the weather now and today, or the forecast for tomorrow or a day this week."

    async def async_reply(self, intent_obj, settings, ask):
        state = ask.state(settings.weather)
        if state is None:
            return Reply("I can't reach the weather.", answer=True)
        asked = ask.slot("wet")  # "rain" or "snow": the question was about it
        today = dt_util.now()
        ahead = days_ahead(ask.slot("day"), today.weekday())
        try:
            forecast = await ask.forecast(settings.weather)
        except HomeAssistantError as err:
            _LOGGER.warning("Voice could not read the forecast of %s: %s", settings.weather, err)
            forecast = []
        target = (today + timedelta(days=ahead)).date()
        entry = next((e for e in forecast if _forecast_date(e) == target), None)
        unit = state.attributes.get("precipitation_unit")
        if ahead == 0:
            return Reply(now_speech(state.state, state.attributes.get("temperature"), entry, unit, asked),
                         answer=True)
        if entry is None:
            if not forecast:
                return Reply("I can't get the forecast.", answer=True)
            last = max((d for e in forecast if (d := _forecast_date(e)) is not None), default=None)
            through = f" It goes up to {last.strftime('%A')}." if last and last < target else ""
            return Reply(f"I don't have the forecast that far ahead.{through}", answer=True)
        label = "Tomorrow" if ahead == 1 else target.strftime("%A")
        return Reply(forecast_speech(label, entry, unit, asked), answer=True)


def _forecast_date(entry: dict) -> date | None:
    when = dt_util.parse_datetime(str(entry.get("datetime") or ""))
    return dt_util.as_local(when).date() if when else None


# ---- Music ----

SPOTIFY_SEARCH = "https://api.spotify.com/v1/search"
# The most Spotify gives of each kind since February 2026.
SPOTIFY_LIMIT = 10
# The start of what was said, before the music: "can you play me", "please play".
_PLAY = re.compile(r"^\W*(?:(?:can|could|would|will) you\s+)?(?:please\s+)?play\s+", re.IGNORECASE)


class NoSpotify(Exception):
    """Spotify can't be asked: say this."""


class Spotify:
    """Spotify's search, with the account Home Assistant's Spotify integration signed in to. Its
    sign-in (an OAuth2Session at entry.runtime_data.session) keeps the token fresh."""

    def __init__(self, hass: HomeAssistant):
        self.hass = hass
        entries = [e for e in hass.config_entries.async_entries("spotify") if e.state is ConfigEntryState.LOADED]
        if not entries:
            raise NoSpotify("Spotify isn't connected to the house.")
        self.entry = entries[0]
        self.session = getattr(getattr(self.entry, "runtime_data", None), "session", None)
        if self.session is None:
            raise NoSpotify("Spotify isn't connected to the house.")

    def address(self, uri: str, kind: str) -> tuple[str, str]:
        """How Home Assistant's media browser names a Spotify item, which the Sonos speakers play (the
        app's SpotifySearch.address does the same)."""
        return f"spotify://{kind}", f"spotify://{self.entry.entry_id}/{uri}"

    async def search(self, params: dict[str, str]) -> dict:
        try:
            await self.session.async_ensure_token_valid()
            token = self.session.token["access_token"]
            response = await async_get_clientsession(self.hass).get(
                SPOTIFY_SEARCH, params={**params, "limit": str(SPOTIFY_LIMIT)},
                headers={"Authorization": f"Bearer {token}"}, timeout=aiohttp.ClientTimeout(total=8))
            if response.status == 429:
                raise NoSpotify("Spotify is busy. Try again in a minute.")
            if response.status in (401, 403):
                raise NoSpotify("Spotify needs signing in again in Home Assistant.")
            response.raise_for_status()
            return await response.json()
        except NoSpotify:
            raise
        except (aiohttp.ClientError, asyncio.TimeoutError, KeyError, HomeAssistantError) as err:
            _LOGGER.warning("Voice could not search Spotify: %s", err)
            raise NoSpotify("I can't reach Spotify.") from err


class PlayMusic(HearthsideIntent):
    intent_type = "HearthsidePlayMusic"
    description = "Searches Spotify and plays what it finds on a room's speakers, or on every room's."

    async def async_reply(self, intent_obj, settings, ask):
        on_spotify = re.compile(r"\s+(?:on|from|with) spotify\W*$", re.IGNORECASE)
        words = on_spotify.sub("", ask.slot_text("query") or "").strip()
        said_room = ask.slot_text("room")
        if said_room is not None:
            said_room = on_spotify.sub("", said_room).strip()
        if said_room is None:
            # Assist may give "ordinary in the living room" as the music alone: a room at the end is
            # taken off it.
            words, said_room = split_room(words, settings)
        everywhere = ask.slot("scope") == "all" or (said_room is not None and normalize(said_room) in EVERYWHERE)
        if said_room is not None and not everywhere and normalize(said_room) not in HERE \
                and settings.resolve_room(said_room) is None:
            # "Play Stuck in the Middle": no room is called Middle, so it was all the music's name.
            said_room = None
            words = _PLAY.sub("", intent_obj.text_input or "").strip(" .?!") or words
        if not words:
            return Reply("What should I play?")

        lead = ""
        if everywhere:
            room = None
        elif said_room is None or normalize(said_room) in HERE:
            room = ask.here()
        else:
            room = settings.resolve_room(said_room)
            if room not in settings.speakers:
                lead = f"The {settings.room_name(room)} has no speaker. "
        if not everywhere and (room is None or room not in settings.speakers):
            choices = [music_choice(words, settings.room_name(r)) for r in settings.rooms_with_speakers()]
            return Reply(f"{lead}Which room?", answer=True, choices=choices)

        rooms = settings.rooms_with_speakers() if everywhere else [room]
        players = [p for r in rooms for p in settings.speakers[r] if ask.state(p) is not None]
        where = "everywhere" if everywhere else f"in the {settings.room_name(room)}"
        if not players:
            return Reply(f"I can't reach the speakers {where}.", room=room)

        if normalize(words) in RESUME:
            return await self._resume(ask, players, where, room)
        try:
            spotify = Spotify(ask.hass)
            pick, songs = await self._find(spotify, words)
        except NoSpotify as err:
            return Reply(str(err), room=room)
        if pick is None:
            return Reply(f"I couldn't find {words} on Spotify.", room=room)

        named = [(_player_name(ask, p), p) for p in players]
        try:
            await self._group(ask, players)
            for i, song in enumerate(songs or [pick]):
                kind, item = spotify.address(song.uri, song.kind)
                await ask.call("media_player", "play_media", players[0], media_content_type=kind,
                               media_content_id=item, enqueue="replace" if i == 0 else "add")
        except HomeAssistantError as err:
            _LOGGER.warning("Voice could not play %s on %s: %s", pick.uri, players, err)
            return Reply(f"I couldn't play it {where}.", room=room, failed=named)
        return Reply(music_speech(pick, where), room=room, done=named)

    async def _find(self, spotify: Spotify, words: str):
        """The best match, and for an artist the songs of theirs to play. Searches once more for the
        words as said when a reading of them finds nothing ("Stand by Me" is not "Stand" by Me)."""
        asked = read_music(words)
        pick = pick_music(await spotify.search(spotify_query(asked)), asked)
        if pick is None and (asked.by or asked.kind):
            plain = MusicAsk(normalize(words), loose=asked.loose)
            pick = pick_music(await spotify.search(spotify_query(plain)), plain)
        if pick is None or pick.kind != "artist":
            return pick, None
        found = await spotify.search({"q": f'artist:"{pick.name}"', "type": "track"})
        songs = artist_songs(found, pick.uri)
        return (pick, songs) if songs else (None, None)

    async def _group(self, ask: Ask, players: list[str]) -> None:
        """Plays only where asked: the first speaker leaves a group with other rooms, and the rest of
        the asked-for speakers join it."""
        first = ask.state(players[0])
        members = list((first.attributes.get("group_members") or []) if first else [])
        if any(m not in players for m in members if m != players[0]):
            await ask.call("media_player", "unjoin", players[0])
            members = [players[0]]
        others = [p for p in players[1:] if p not in members]
        if others:
            await ask.call("media_player", "join", players[0], group_members=others)

    async def _resume(self, ask: Ask, players: list[str], where: str, room: str | None) -> Reply:
        named = [(_player_name(ask, p), p) for p in players]
        try:
            await self._group(ask, players)
            await ask.call("media_player", "media_play", players[0])
        except HomeAssistantError as err:
            _LOGGER.warning("Voice could not play on %s: %s", players, err)
            return Reply(f"I couldn't play {where}.", room=room, failed=named)
        return Reply(f"Playing {where}.", room=room, done=named)


def _player_name(ask: Ask, entity_id: str) -> str:
    state = ask.hass.states.get(entity_id)
    return state.name if state is not None else entity_id


HANDLERS = (DoorStatus, LockDoor, UnlockDoor, ShowCamera, WhosHome, WhereIs, Blinds, HouseCheck, Arm,
            AlarmOff, Routine, PetSnack, Litter, Weather, PlayMusic)
