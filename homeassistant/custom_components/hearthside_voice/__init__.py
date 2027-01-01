"""Hearthside Voice: the house's own sentences for Assist, Home Assistant's voice assistant.

Turned on by a `hearthside_voice:` line in configuration.yaml. Assist reads the sentences from
/config/custom_sentences/en/hearthside_voice.yaml (master copy: homeassistant/custom_sentences/en/) and
hands what they match to the intents here, which act and answer. The app (typed or spoken on the
phone) and the speakers in the rooms both reach the house this way, so they understand the same things.

Its settings (the blinds and speakers in each room, the routines voice may run, the front door, the
alarm, the pets) are in /config/hearthside_voice.yaml; the people come from /config/hearthside_presence.yaml and the
rooms from the app's floor plan (hearthside_presence/layout.json). After editing the settings, run the
action `hearthside_voice.reload`, which also has Assist read the sentences again.

Three rules that never bend:
1. Voice never unlocks the front door. "Unlock the front door" only answers "Use the app to unlock
   the front door", marked so the app brings up Face ID. Nothing here calls lock.unlock or lock.open.
2. Voice never turns the alarm off. "Turn the alarm off" only answers "Use the app to turn the alarm
   off". Nothing here calls alarm_control_panel.alarm_disarm. A routine that touches the lock or the
   alarm (directly, through a device, or through a scene or script it runs) is not run by voice.
3. The lock and the alarm panel are never exposed to Assist: exposure is for every speaker at once,
   with no code. binary_sensor.hearthside_voice_exposed ("Voice exposure problem") turns on, with the
   exposed ids in its `entities` attribute, if any lock.* or alarm_control_panel.* ever is. It checks
   at startup, when the entity registry or the exposure settings change, and every 10 minutes.

The intents: HearthsideDoorStatus, HearthsideLockDoor, HearthsideUnlockDoor (refuses), HearthsideShowCamera
(app only), HearthsideWhosHome, HearthsideWhereIs, HearthsideBlinds, HearthsideHouseCheck, HearthsideArm,
HearthsideAlarmOff (refuses), HearthsideRoutine, HearthsidePetSnack, HearthsideLitter, HearthsideWeather (now
and today, or the daily forecast for tomorrow or a day this week, from the weather entity the settings
name) and HearthsidePlayMusic ("play Ordinary in the living room": searched on Spotify with the Spotify
integration's sign-in, played on the room's speakers the settings name). Volume and pausing are Home
Assistant's own intents. Claude (the assistant's language model) gets HearthsidePlayMusic as a tool,
hearthside_voice__play_music, in the "Device control" tool set: see llm.py.

"Here" (the blinds with no room said): from a speaker, the speaker's area, matched to the app's
rooms by name or alias; from the app, the person whose Home Assistant user is asking, and the room
hearthside_presence puts them in (sensor.<key>_place). When "here" has no blinds or can't be told, the
answer is "Which blinds?" with choices.

What a speaker was asked goes to the logbook (the app's Activity): name "Voice", message
"<area>: <sentence> — <answer>", domain hearthside_voice, and entity_id the speaker's assist_satellite
entity when there is one (the app's Activity asks the logbook by entity). The app's own requests are
not logged.

The reply the app reads (a fixed contract; the app's Voice.swift depends on it):
- Speech: one short sentence, response.speech.plain.speech.
- The mark: response.speech.plain.extra_data = {"hearthside": mark}. The mark has only these keys, each
  left out when it does not apply:
  - "action": "unlock_front_door", "alarm_off", "front_camera", "arm_home" or "arm_away": something
    only the app can finish. The integration did nothing.
  - "card": "front_door", "people", "shades", "house_check" or "pets": the card to show.
  - "room": the app room id acted on or asked about ("office").
  - "undo": {cover entity id: its position before, 0-100} for blinds moved.
  - "choices": [{"label": "Office", "say": "close the office blinds"}] when asking which one; the
    speech is then "Which blinds?" (or "Which room?" for music). Saying (or sending) a choice's `say`
    is the answer.
- What was acted on: response.data.success, a list of {"type": "entity", "name", "id"}; what failed,
  response.data.failed.
- response_type: "query_answer" for answers to questions (and "Which blinds?"), "action_done" for
  everything else, refusals included: a refusal is action_done with an empty success list and an
  `action` in its mark. "error" only comes from Assist itself (a sentence it did not understand).
"""
from __future__ import annotations

import json
import logging
from pathlib import Path

import yaml

from homeassistant.core import HomeAssistant, ServiceCall
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers import intent
from homeassistant.helpers.discovery import async_load_platform

from .intents import DOMAIN, HANDLERS
from .words import Settings, SettingsError

_LOGGER = logging.getLogger(__name__)

SETTINGS_FILE = "hearthside_voice.yaml"
PRESENCE_FILE = "hearthside_presence.yaml"
LAYOUT = Path(__file__).parent.parent / "hearthside_presence" / "layout.json"


async def async_setup(hass: HomeAssistant, config: dict) -> bool:
    if DOMAIN not in config:
        return True
    voice = Voice(hass)
    # Bad settings don't stop Home Assistant starting: each intent says what is wrong, and
    # hearthside_voice.reload picks up the fix.
    await voice.async_load()
    hass.data[DOMAIN] = voice
    for handler in HANDLERS:
        intent.async_register(hass, handler(voice))

    async def reload(call: ServiceCall) -> None:
        if not await voice.async_load():
            raise HomeAssistantError(f"Voice settings were not loaded: {voice.last_error}")
        # The sentences may have changed with the settings (a new routine): have Assist read them again.
        if hass.services.has_service("conversation", "reload"):
            await hass.services.async_call("conversation", "reload", {}, blocking=True, context=call.context)

    hass.services.async_register(DOMAIN, "reload", reload)
    hass.async_create_task(async_load_platform(hass, "binary_sensor", DOMAIN, {}, config))
    return True


def _read_files(config_dir: str) -> Settings:
    folder = Path(config_dir)
    try:
        with open(folder / SETTINGS_FILE, encoding="utf-8") as f:
            voice = yaml.safe_load(f)
        with open(folder / PRESENCE_FILE, encoding="utf-8") as f:
            presence = yaml.safe_load(f) or {}
        with open(LAYOUT, encoding="utf-8") as f:
            layout = json.load(f)
    except OSError as err:
        raise SettingsError(f"{Path(err.filename).name} could not be read: {err.strerror}") from err
    except yaml.YAMLError as err:
        raise SettingsError(f"not valid YAML: {err}") from err
    return Settings.from_files(voice, presence, layout)


class Voice:
    """Holds the settings the intents follow."""

    def __init__(self, hass: HomeAssistant):
        self.hass = hass
        self.settings: Settings | None = None
        self.problem: str | None = "not loaded yet"
        # Why the last load failed, even when older settings are still in use.
        self.last_error: str | None = None

    async def async_load(self) -> bool:
        """Reads the settings. On a mistake the last good settings stay in use."""
        try:
            settings = await self.hass.async_add_executor_job(_read_files, self.hass.config.config_dir)
        except SettingsError as err:
            self.last_error = str(err)
            if self.settings is None:
                self.problem = str(err)
                _LOGGER.error("Voice is not set up: %s", err)
            else:
                _LOGGER.error("%s was not loaded, keeping the last settings: %s", SETTINGS_FILE, err)
            return False
        self.settings, self.problem, self.last_error = settings, None, None
        return True
