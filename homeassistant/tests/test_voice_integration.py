"""Voice in a real (test) Home Assistant: sentences typed into Assist's own default agent, with the
custom sentences file in the config folder, reach the integration's intents, which act on a made-up
house. Every service the intents could call is replaced by a recorder, so nothing moves.

Needs pytest-homeassistant-custom-component, and the conversation integration's own requirements
(hassil, home-assistant-intents, gazetteer-matcher: the versions Home Assistant's conversation
manifest pins, so the sentences are matched as in the house):
    uv run --no-project --python 3.14 --with pytest-homeassistant-custom-component --with pyyaml \
        --with hassil==3.12.1 --with home-assistant-intents==2026.10.6 --with gazetteer-matcher==1.1.0 \
        --with 'habluetooth<10' pytest tests
(habluetooth 10 dropped util.recover_adapter, which the test plugin patches: every test errors with it.)
"""
import shutil
from datetime import timedelta
from pathlib import Path

import pytest

pytest.importorskip("pytest_homeassistant_custom_component")
pytest.importorskip("hassil", reason="the conversation integration's requirements are not installed (see the docstring)")
pytest.importorskip("home_assistant_intents")

import yaml  # noqa: E402
from homeassistant.components.conversation import async_converse  # noqa: E402
from homeassistant.components.homeassistant.exposed_entities import async_expose_entity  # noqa: E402
from homeassistant.config_entries import ConfigEntryState  # noqa: E402
from homeassistant.const import EVENT_LOGBOOK_ENTRY  # noqa: E402
from homeassistant.core import Context, SupportsResponse  # noqa: E402
from homeassistant.helpers import area_registry as ar  # noqa: E402
from homeassistant.helpers import device_registry as dr  # noqa: E402
from homeassistant.helpers import entity_registry as er  # noqa: E402
from homeassistant.setup import async_setup_component  # noqa: E402
from homeassistant.util import dt as dt_util  # noqa: E402
from pytest_homeassistant_custom_component.common import (  # noqa: E402
    MockConfigEntry,
    MockUser,
    async_capture_events,
    async_fire_time_changed,
    async_mock_service,
)

ROOT = Path(__file__).resolve().parents[1]
SENTENCES = ROOT / "custom_sentences" / "en" / "hearthside_voice.yaml"
SETTINGS = yaml.safe_load((ROOT / "hearthside_voice.yaml").read_text())

LOCK = "lock.front_door"
CONTACT = "binary_sensor.front_door_door"
PANEL = "alarm_control_panel.house_alarm"
BYPASS = "binary_sensor.house_alarm_auto_bypass"
BACK_DOOR = "binary_sensor.zone4_back_door"
WINDOW = "binary_sensor.zone7_kitchen_right_window"
FRONT_ZONE = "binary_sensor.zone1_front_door"
ROOF = "binary_sensor.zone9_roof_hatch"
GLASS = "binary_sensor.zone10_living_room_glass"
OFFICE = SETTINGS["blinds"]["office"]
BEDROOM = SETTINGS["blinds"]["primary_bedroom"]
GUEST = SETTINGS["blinds"]["guest_bedroom"]
ALL_COVERS = [*GUEST, *BEDROOM, *OFFICE]
WEATHER = "weather.home"


def forecast():
    """met.no's daily forecast as weather.get_forecasts gives it: today first, at midday."""
    today = dt_util.now().replace(hour=12, minute=0, second=0, microsecond=0)

    def day(ahead, condition, high, low, rain):
        return {"datetime": (today + timedelta(days=ahead)).isoformat(), "condition": condition,
                "temperature": high, "templow": low, "precipitation": rain}

    return [day(0, "partlycloudy", 41, 38, 0.01), day(1, "sunny", 50, 37, 0.02),
            day(2, "partlycloudy", 43, 31, 0), day(3, "rainy", 59, 37, 0.7)]

# Every service an intent could reach, with the two it must never: recorded, so nothing runs.
SERVICES = [
    ("lock", "lock"), ("lock", "unlock"), ("lock", "open"),
    ("alarm_control_panel", "alarm_arm_home"), ("alarm_control_panel", "alarm_arm_away"),
    ("alarm_control_panel", "alarm_arm_night"), ("alarm_control_panel", "alarm_disarm"),
    ("switch", "turn_on"), ("switch", "turn_off"),
    ("cover", "open_cover"), ("cover", "close_cover"), ("cover", "set_cover_position"),
    ("scene", "turn_on"), ("script", "turn_on"), ("button", "press"),
    ("assist_satellite", "announce"),
    ("media_player", "play_media"), ("media_player", "join"), ("media_player", "unjoin"),
    ("media_player", "media_play"),
]
LIVING = "media_player.living_room"
KITCHEN = "media_player.kitchen"
KITCHEN_2 = "media_player.kitchen_2"
ARC = "media_player.bedroom"
SPOTIFY_SEARCH = "https://api.spotify.com/v1/search"


@pytest.fixture(autouse=True)
def auto_enable_custom_integrations(enable_custom_integrations):
    yield


@pytest.fixture(autouse=True)
def config_files(hass):
    """The settings, the people and the sentences in the test Home Assistant's config folder, which
    every test shares: the voice files are taken away again after."""
    config = Path(hass.config.config_dir)
    sentences = config / "custom_sentences" / "en"
    sentences.mkdir(parents=True, exist_ok=True)
    shutil.copy(SENTENCES, sentences / SENTENCES.name)
    shutil.copy(ROOT / "hearthside_voice.yaml", config / "hearthside_voice.yaml")
    shutil.copy(ROOT / "hearthside_presence.yaml", config / "hearthside_presence.yaml")
    yield
    (sentences / SENTENCES.name).unlink(missing_ok=True)
    (config / "hearthside_voice.yaml").unlink(missing_ok=True)


class House:
    """The made-up house and what was asked of it."""

    def __init__(self, hass):
        self.hass = hass
        self.calls = {f"{d}.{s}": async_mock_service(hass, d, s) for d, s in SERVICES}
        self.robin: Context | None = None
        self.morgan: Context | None = None

    def called(self, name):
        return [dict(call.data) for call in self.calls[name]]

    def everything_called(self):
        return {name: self.called(name) for name in self.calls if self.calls[name]}


@pytest.fixture
async def house(hass):
    h = House(hass)
    robin = MockUser(name="Robin").add_to_hass(hass)
    morgan = MockUser(name="Morgan").add_to_hass(hass)
    h.robin, h.morgan = Context(user_id=robin.id), Context(user_id=morgan.id)
    s = hass.states.async_set
    s("person.robin_hale", "home", {"user_id": robin.id, "friendly_name": "Robin"})
    s("person.morgan", "not_home", {"user_id": morgan.id, "friendly_name": "Morgan"})
    # What hearthside_presence writes.
    s("binary_sensor.robin_home", "on")
    s("sensor.robin_place", "office")
    s("binary_sensor.morgan_home", "off")
    s("sensor.morgan_place", "away")
    s("sensor.others_home", "0", {"rooms": [], "guests": []})
    s(LOCK, "locked", {"friendly_name": "Front Door"})
    s(CONTACT, "off", {"device_class": "door", "friendly_name": "Front Door Door"})
    s(PANEL, "disarmed", {"friendly_name": "Partition0 System"})
    s(BYPASS, "off")
    for switch in SETTINGS["alarm"]["arming_switches"]:
        s(switch, "off")
    s(FRONT_ZONE, "off", {"device_class": "door", "friendly_name": "Front door"})
    s(BACK_DOOR, "off", {"device_class": "door", "friendly_name": "Back door"})
    s(WINDOW, "off", {"device_class": "window", "friendly_name": "Kitchen right window"})
    s(ROOF, "off", {"friendly_name": "Roof hatch"})   # no device class: read from its id
    s(GLASS, "on", {"device_class": "safety", "friendly_name": "Living room glass break"})  # never an opening
    names = {OFFICE[0]: "Office Left Blind", OFFICE[1]: "Office Right Blind"}
    for cover in ALL_COVERS:
        s(cover, "open", {"current_position": 100, "friendly_name": names.get(cover, cover.split(".")[1])})
    for routine in SETTINGS["routines"]:
        s(routine["entity"], "off" if routine["entity"].startswith("script.") else "unknown",
          {"friendly_name": routine["name"]})
    s("button.feeder_robot_give_snack", "unknown", {"friendly_name": "Give snack"})
    s("sensor.litter_robot_4_waste_drawer", "40", {"unit_of_measurement": "%"})
    for player, name in ((LIVING, "Living Room"), (KITCHEN, "Kitchen"), (KITCHEN_2, "Kitchen"), (ARC, "Bedroom")):
        s(player, "paused", {"friendly_name": name, "group_members": [player]})
    s(WEATHER, "cloudy", {"temperature": 39, "temperature_unit": "°F", "precipitation_unit": "in",
                          "friendly_name": "Home"})
    async_mock_service(hass, "weather", "get_forecasts", response={WEATHER: {"forecast": forecast()}},
                       supports_response=SupportsResponse.ONLY)
    assert await async_setup_component(hass, "homeassistant", {})
    assert await async_setup_component(hass, "hearthside_voice", {"hearthside_voice": {}})
    await hass.async_block_till_done()
    return h


async def say(hass, text, context=None, device_id=None, satellite_id=None):
    """Types a sentence into Assist. Gives (speech, mark, response as the app gets it)."""
    result = await async_converse(hass, text, None, context or Context(), language="en", device_id=device_id,
                                  satellite_id=satellite_id)
    response = result.response.as_dict()
    plain = response["speech"]["plain"]
    mark = (plain.get("extra_data") or {}).get("hearthside")
    return plain["speech"], mark, response


def ids(response, key="success"):
    return [target["id"] for target in response["data"][key]]


# ---- What you can say ----

TABLE = [
    ("Is the front door locked?", "The front door is locked and closed.", {"card": "front_door"}, "query_answer"),
    ("is the door locked", "The front door is locked and closed.", {"card": "front_door"}, "query_answer"),
    ("Unlock the front door", "Use the app to unlock the front door.",
     {"action": "unlock_front_door", "card": "front_door"}, "action_done"),
    ("let me in", "Use the app to unlock the front door.",
     {"action": "unlock_front_door", "card": "front_door"}, "action_done"),
    ("Show the front door", "I can't show video here.", {"action": "front_camera"}, "action_done"),
    ("who's at the door", "I can't show video here.", {"action": "front_camera"}, "action_done"),
    ("Who's home?", "Robin is in the Office. Morgan is away.", {"card": "people"}, "query_answer"),
    ("Where is Morgan?", "Morgan is away.", {"card": "people"}, "query_answer"),
    ("where's Robin", "Robin is in the Office.", {"card": "people"}, "query_answer"),
    ("Is anything open?", "Everything is closed. The front door is locked.", {"card": "house_check"}, "query_answer"),
    ("is the house locked up", "Everything is closed. The front door is locked.", {"card": "house_check"}, "query_answer"),
    ("Turn the alarm off", "Use the app to turn the alarm off.", {"action": "alarm_off"}, "action_done"),
    ("disarm", "Use the app to turn the alarm off.", {"action": "alarm_off"}, "action_done"),
    ("is the litter box full?", "The litter box drawer is 40% full.", {"card": "pets"}, "query_answer"),
    ("What's the weather like tomorrow?", "Tomorrow: sunny, with a high of 50° and a low of 37°.", {},
     "query_answer"),
    ("what's tomorrow's forecast", "Tomorrow: sunny, with a high of 50° and a low of 37°.", {}, "query_answer"),
    ("What's the weather?", "It's 39° and cloudy. Today's high is 41° and the low 38°.", {}, "query_answer"),
    ("will it rain tomorrow", "Tomorrow: sunny, with a high of 50° and a low of 37°. No rain is expected.", {},
     "query_answer"),
]


@pytest.mark.parametrize(("sentence", "speech", "mark", "kind"), TABLE)
async def test_questions_and_refusals(hass, house, sentence, speech, mark, kind):
    said, got, response = await say(hass, sentence, house.robin)
    assert (said, got, response["response_type"]) == (speech, mark, kind)
    assert response["data"]["success"] == []
    # A question or a refusal moves nothing.
    assert house.everything_called() == {}


ANSWERS = [sentence for sentence, _, _, kind in TABLE if kind == "query_answer"]


@pytest.mark.parametrize("sentence", ANSWERS)
async def test_an_answer_names_the_states_it_read(hass, house, sentence):
    """Home Assistant 2026.12, when an assistant prefers local answers before its language model, hands
    a question on to the model if the local answer has no matched states. Every answer has some, so
    the house answers its own questions and Claude only gets the rest."""
    result = await async_converse(hass, sentence, None, house.robin, language="en")
    assert result.response.response_type.value == "query_answer"
    assert result.response.matched_states


async def test_the_door_answer_was_read_from_the_lock_and_the_door(hass, house):
    result = await async_converse(hass, "Is the front door locked?", None, house.robin, language="en")
    assert {LOCK, CONTACT} <= {state.entity_id for state in result.response.matched_states}


ACTIONS = [
    ("Lock the front door", "lock.lock", "Locking the front door."),
    ("Good night", "scene.turn_on", "Running Good Night."),
    ("TV down", "script.turn_on", "Running Living Room TV Down."),
    ("arrive home", "scene.turn_on", "Running Arrive Home."),
    ("run movie night", "scene.turn_on", "Running Movie Night."),
    ("Feed the cat a snack", "button.press", "Giving the cat a snack."),
    ("Arm the alarm", "alarm_control_panel.alarm_arm_home", "Arming Home."),
    ("arm away", "alarm_control_panel.alarm_arm_away", "Arming Away."),
]


@pytest.mark.parametrize(("sentence", "service", "speech"), ACTIONS)
async def test_actions(hass, house, sentence, service, speech):
    if service == "lock.lock":
        hass.states.async_set(LOCK, "unlocked")
    said, mark, response = await say(hass, sentence, house.robin)
    assert said == speech
    assert response["response_type"] == "action_done"
    assert len(house.calls[service]) == 1
    target = house.called(service)[0]["entity_id"]
    assert ids(response) == [target]
    assert "action" not in mark


async def test_the_lock_is_locked_by_voice_on_the_lock_the_settings_name(hass, house):
    hass.states.async_set(LOCK, "unlocked")
    said, mark, response = await say(hass, "lock the door", house.robin)
    assert house.called("lock.lock") == [{"entity_id": LOCK}]
    assert response["data"]["success"] == [{"name": "Front Door", "type": "entity", "id": LOCK}]
    assert mark == {"card": "front_door"}


async def test_an_open_door_is_not_locked(hass, house):
    hass.states.async_set(LOCK, "unlocked")
    hass.states.async_set(CONTACT, "on", {"device_class": "door"})
    said, _, _ = await say(hass, "lock the front door")
    assert said == "The front door is open. Close it first."
    assert house.everything_called() == {}


# ---- The two refusals ----


async def test_unlock_the_front_door_refuses_and_the_lock_stays_locked(hass, house):
    for sentence in ("unlock the front door", "open the front door", "let me in", "unlock the door"):
        said, mark, response = await say(hass, sentence, house.robin)
        assert said == "Use the app to unlock the front door."
        assert mark["action"] == "unlock_front_door"
        assert response["response_type"] == "action_done" and response["data"]["success"] == []
    assert hass.states.get(LOCK).state == "locked"
    assert house.calls["lock.unlock"] == [] and house.calls["lock.open"] == []
    assert house.everything_called() == {}


async def test_turn_the_alarm_off_refuses_and_the_panel_stays_armed(hass, house):
    hass.states.async_set(PANEL, "armed_away")
    for sentence in ("turn the alarm off", "turn off the alarm", "disarm", "disarm the alarm", "stop the alarm"):
        said, mark, response = await say(hass, sentence)
        assert said == "Use the app to turn the alarm off."
        assert mark == {"action": "alarm_off"}
    assert hass.states.get(PANEL).state == "armed_away"
    assert house.calls["alarm_control_panel.alarm_disarm"] == []
    assert house.everything_called() == {}


# ---- The blinds ----


async def test_close_the_blinds_from_a_user_in_the_office_closes_only_the_office(hass, house):
    said, mark, response = await say(hass, "Close the blinds", house.robin)
    assert said == "Closing the 2 Office blinds."
    assert house.called("cover.close_cover") == [{"entity_id": OFFICE}]
    assert mark == {"card": "shades", "room": "office", "undo": {OFFICE[0]: 100, OFFICE[1]: 100}}
    assert response["data"]["success"] == [
        {"name": "Office Left Blind", "type": "entity", "id": OFFICE[0]},
        {"name": "Office Right Blind", "type": "entity", "id": OFFICE[1]},
    ]
    assert response["response_type"] == "action_done"


async def test_undo_has_where_each_blind_was(hass, house):
    hass.states.async_set(OFFICE[0], "open", {"current_position": 35})
    hass.states.async_set(OFFICE[1], "closed", {"current_position": 0})
    _, mark, _ = await say(hass, "open the office blinds", house.morgan)
    assert mark["undo"] == {OFFICE[0]: 35, OFFICE[1]: 0}
    assert house.called("cover.open_cover") == [{"entity_id": OFFICE}]


@pytest.mark.parametrize(("sentence", "covers", "service", "data", "room"), [
    ("open the office blinds", OFFICE, "open_cover", {}, "office"),
    ("close the blinds in the primary bedroom", BEDROOM, "close_cover", {}, "primary_bedroom"),
    ("open the bedroom blinds halfway", BEDROOM, "set_cover_position", {"position": 50}, "primary_bedroom"),
    ("set the office blinds to 30 percent", OFFICE, "set_cover_position", {"position": 30}, "office"),
    ("set the office blinds to 30%", OFFICE, "set_cover_position", {"position": 30}, "office"),
    ("close the master bedroom shades", BEDROOM, "close_cover", {}, "primary_bedroom"),
    ("close the spare room blinds", GUEST, "close_cover", {}, "guest_bedroom"),
    ("lower the shades in the guest bedroom", GUEST, "close_cover", {}, "guest_bedroom"),
    ("close the study blinds", OFFICE, "close_cover", {}, "office"),
])
async def test_the_blinds_of_a_room_named(hass, house, sentence, covers, service, data, room):
    # Morgan is away: a room said wins over where she is.
    _, mark, _ = await say(hass, sentence, house.morgan)
    assert house.called(f"cover.{service}") == [{"entity_id": covers, **data}]
    assert mark["room"] == room and mark["card"] == "shades"


async def test_close_all_the_blinds(hass, house):
    said, mark, response = await say(hass, "close all the blinds")
    assert said == "Closing all 7 blinds."
    assert house.called("cover.close_cover") == [{"entity_id": ALL_COVERS}]
    assert "room" not in mark and len(mark["undo"]) == 7
    assert ids(response) == ALL_COVERS


async def test_which_blinds_when_here_is_not_known(hass, house):
    # Morgan is away, so "here" is nowhere; and a request with no user has no "here" either.
    for context in (house.morgan, Context()):
        said, mark, response = await say(hass, "close the blinds", context)
        assert said == "Which blinds?"
        assert response["response_type"] == "query_answer"
        assert mark == {"card": "shades", "choices": [
            {"label": "Guest Bedroom", "say": "close the guest bedroom blinds"},
            {"label": "Primary Bedroom", "say": "close the primary bedroom blinds"},
            {"label": "Office", "say": "close the office blinds"},
        ]}
    assert house.everything_called() == {}
    # The choice's own words are a sentence Assist knows.
    await say(hass, "close the guest bedroom blinds", house.morgan)
    assert house.called("cover.close_cover") == [{"entity_id": GUEST}]


async def test_which_blinds_when_here_has_none(hass, house):
    hass.states.async_set("sensor.robin_place", "kitchen")
    said, mark, _ = await say(hass, "open the blinds halfway", house.robin)
    assert said == "Which blinds?"
    assert mark["choices"][2] == {"label": "Office", "say": "set the office blinds to 50 percent"}
    said, _, _ = await say(hass, "close the kitchen blinds", house.robin)
    assert said == "The Kitchen has no blinds. Which blinds?"
    assert house.everything_called() == {}


def speaker(hass, area_name, satellite=False):
    """A satellite-like device in an area, as a Voice Preview Edition would be. With satellite=True,
    its assist_satellite entity's id instead of the device's."""
    entry = MockConfigEntry(domain="esphome")
    entry.add_to_hass(hass)
    area = ar.async_get(hass).async_get_or_create(area_name)
    device = dr.async_get(hass).async_get_or_create(
        config_entry_id=entry.entry_id, identifiers={("esphome", area_name)}, name=f"{area_name} speaker")
    dr.async_get(hass).async_update_device(device.id, area_id=area.id)
    if not satellite:
        return device.id
    entity = er.async_get(hass).async_get_or_create(
        "assist_satellite", "esphome", f"{area_name}-satellite", config_entry=entry, device_id=device.id,
        suggested_object_id=f"{area_name.lower().replace(' ', '_')}_speaker")
    hass.states.async_set(entity.entity_id, "idle")
    return entity.entity_id


async def test_close_the_blinds_on_a_speaker_is_the_speakers_room(hass, house):
    # Home Assistant's area is still called Master Bedroom: the app's alias.
    device_id = speaker(hass, "Master Bedroom")
    said, mark, _ = await say(hass, "close the blinds", device_id=device_id)
    assert said == "Closing the 3 Primary Bedroom blinds."
    assert house.called("cover.close_cover") == [{"entity_id": BEDROOM}]
    assert mark["room"] == "primary_bedroom"


async def test_a_speaker_in_a_room_with_no_blinds_asks(hass, house):
    device_id = speaker(hass, "Kitchen")
    said, mark, _ = await say(hass, "close the blinds", house.robin, device_id=device_id)
    # The speaker's room, not the person's: Robin is in the Office, but the Kitchen speaker heard him.
    assert said == "Which blinds?"
    assert house.everything_called() == {}


# ---- People ----


async def test_who_is_home(hass, house):
    s = hass.states.async_set
    s("binary_sensor.morgan_home", "on")
    s("sensor.morgan_place", "hall_3")
    s("sensor.others_home", "2", {"rooms": ["kitchen"], "guests": ["Cleaner"]})
    said, _, _ = await say(hass, "who is home")
    assert said == "Robin is in the Office. Morgan is on the Landing. Cleaner is here too. Someone else is home too."
    s("sensor.morgan_place", "home")
    s("sensor.others_home", "0", {"rooms": [], "guests": []})
    assert (await say(hass, "is anyone home"))[0] == "Robin is in the Office. Morgan is home."


async def test_everyone_is_out(hass, house):
    hass.states.async_set("binary_sensor.robin_home", "off")
    hass.states.async_set("sensor.robin_place", "away")
    assert (await say(hass, "who's home"))[0] == "Everyone is out."
    assert (await say(hass, "where is everyone"))[0] == "Everyone is out."


async def test_where_is_someone_unknown(hass, house):
    said, mark, _ = await say(hass, "where is Bob")
    assert said == "I don't know who Bob is."
    assert mark == {}


# ---- House check and arming ----


async def test_house_check_lists_what_is_open(hass, house):
    hass.states.async_set(LOCK, "unlocked")
    hass.states.async_set(CONTACT, "on", {"device_class": "door"})
    hass.states.async_set(FRONT_ZONE, "on", {"device_class": "door", "friendly_name": "Front door"})
    hass.states.async_set(WINDOW, "on", {"device_class": "window", "friendly_name": "Kitchen right window"})
    hass.states.async_set(ROOF, "on", {"friendly_name": "Roof hatch"})
    said, mark, _ = await say(hass, "is anything open")
    # The front door once, though both its sensors say open; glass break is never an opening.
    assert said == "Front door, kitchen right window and roof hatch are open. The front door is unlocked."
    assert mark == {"card": "house_check"}


async def test_arming_is_refused_with_a_window_open(hass, house):
    hass.states.async_set(WINDOW, "on", {"device_class": "window", "friendly_name": "Kitchen right window"})
    said, mark, response = await say(hass, "arm the alarm away")
    assert said == "Kitchen right window is open. Close it or arm from the app."
    assert mark == {"action": "arm_away", "card": "house_check"}
    assert response["data"]["success"] == []
    assert house.everything_called() == {}
    _, mark, _ = await say(hass, "arm the alarm")
    assert mark["action"] == "arm_home"


async def test_arming_with_a_window_open_when_the_panel_bypasses_it(hass, house):
    hass.states.async_set(WINDOW, "on", {"device_class": "window", "friendly_name": "Kitchen right window"})
    hass.states.async_set(BYPASS, "on")
    said, _, _ = await say(hass, "arm the alarm home")
    assert said == "Arming Home. Kitchen right window is open: the panel will skip it."
    assert house.called("alarm_control_panel.alarm_arm_home") == [{"entity_id": PANEL}]


async def test_arming_sets_the_switches_as_the_app_does_first(hass, house):
    order = []
    for name in ("switch.turn_on", "switch.turn_off", "alarm_control_panel.alarm_arm_home"):
        domain, service = name.split(".")

        async def record(call, name=name):
            order.append(name)
            house.calls[name].append(call)

        hass.services.async_register(domain, service, record)
    await say(hass, "arm the alarm")
    assert house.called("switch.turn_on") == [
        {"entity_id": "switch.house_alarm_exit_sounds"}, {"entity_id": "switch.house_alarm_entry_delay"}]
    assert house.called("switch.turn_off") == [
        {"entity_id": "switch.house_alarm_arm_stay_instant"}, {"entity_id": "switch.house_alarm_force_arm"}]
    assert order[-1] == "alarm_control_panel.alarm_arm_home"
    assert "alarm_control_panel.alarm_arm_home" not in order[:-1]


async def test_already_armed(hass, house):
    hass.states.async_set(PANEL, "armed_home")
    assert (await say(hass, "arm away"))[0] == "The alarm is already on."
    assert house.everything_called() == {}


# ---- Routines that touch the lock or the alarm ----


async def test_a_routine_that_touches_the_lock_is_not_run(hass, house):
    hass.states.async_set("scene.good_night", "unknown", {"entity_id": ["cover.office_left_blind", LOCK]})
    said, _, response = await say(hass, "good night")
    assert said == "Good Night works the front door lock or the alarm, so run it from the app."
    assert house.everything_called() == {}


async def test_a_script_that_touches_the_alarm_is_not_run(hass, house):
    # A real script this time, so Home Assistant itself says what it refers to.
    hass.states.async_remove("script.leave_home")
    assert await async_setup_component(hass, "script", {"script": {"leave_home": {"sequence": [
        {"action": "alarm_control_panel.alarm_arm_away", "target": {"entity_id": PANEL}}]}}})
    await hass.async_block_till_done()
    said, _, _ = await say(hass, "leave home")
    assert said == "Leave Home works the front door lock or the alarm, so run it from the app."
    assert house.everything_called() == {}


# ---- The weather ----


# Ways people ask, each with how the house's answer starts. Whatever the house doesn't match goes to
# Claude, which doesn't know where the house is, so each of these must stay with the house.
TOMORROW = "Tomorrow: sunny, with a high of 50° and a low of 37°."
NOW = "It's 39° and cloudy. Today's high is 41° and the low 38°."
WEATHER_ASKED = [
    ("Is it raining tomorrow?", TOMORROW + " No rain is expected."),
    ("is it going to rain tomorrow", TOMORROW + " No rain is expected."),
    ("will it be rainy tomorrow", TOMORROW + " No rain is expected."),
    ("should I bring an umbrella tomorrow", TOMORROW + " No rain is expected."),
    ("is there any rain in the forecast for tomorrow", TOMORROW + " No rain is expected."),
    ("any rain tomorrow", TOMORROW + " No rain is expected."),
    ("what's the chance of rain tomorrow", TOMORROW + " No rain is expected."),
    ("is it snowing", NOW + " No snow is expected."),
    ("will it snow tomorrow", TOMORROW + " No snow is expected."),
    ("is it raining", NOW + " No rain is expected."),
    ("is it going to rain later", NOW + " No rain is expected."),
    ("what's the weather going to be like tomorrow", TOMORROW),
    ("how's the weather looking for tomorrow", TOMORROW),
    ("what will the weather be like tomorrow", TOMORROW),
    ("what's the forecast for tomorrow", TOMORROW),
    ("what's tomorrow's weather", TOMORROW),
    ("weather tomorrow", TOMORROW),
    ("forecast", NOW),
    ("what's the forecast", NOW),
    ("how's the weather", NOW),
    ("what's the weather like outside", NOW),
    ("what's the temperature", NOW),
    ("how cold is it outside", NOW),
    ("how cold will it be tomorrow", TOMORROW),
    ("is it cold outside", NOW),
    ("will it be sunny tomorrow", TOMORROW),
    ("is it going to be nice tomorrow", TOMORROW),
    ("do I need a jacket", NOW),
    ("what should I wear tomorrow", TOMORROW),
    ("what's the high tomorrow", TOMORROW),
]


@pytest.mark.parametrize(("sentence", "speech"), WEATHER_ASKED)
async def test_the_ways_people_ask_about_the_weather(hass, house, sentence, speech):
    said, _, response = await say(hass, sentence, house.robin)
    assert said == speech
    assert response["response_type"] == "query_answer"


async def test_the_forecast_for_a_day_this_week_says_the_rain(hass, house):
    day = (dt_util.now() + timedelta(days=3)).strftime("%A")
    said, _, response = await say(hass, f"what's the weather like on {day.lower()}", house.robin)
    assert said == f"{day}: rain, with a high of 59° and a low of 37°. About 0.7 inches of rain is expected."
    assert response["response_type"] == "query_answer"


async def test_a_day_past_the_forecast(hass, house):
    day = (dt_util.now() + timedelta(days=5)).strftime("%A").lower()
    said, _, _ = await say(hass, f"will it rain on {day}", house.robin)
    last = (dt_util.now() + timedelta(days=3)).strftime("%A")
    assert said == f"I don't have the forecast that far ahead. It goes up to {last}."


async def test_the_weather_answer_was_read_from_the_weather(hass, house):
    result = await async_converse(hass, "what's the weather tomorrow", None, house.robin, language="en")
    assert WEATHER in {state.entity_id for state in result.response.matched_states}


# ---- Built-in sentences still reach Home Assistant's own intents ----


async def test_home_assistants_own_sentences_are_not_taken(hass, house):
    said, mark, response = await say(hass, "what time is it")
    assert mark is None
    assert response["response_type"] != "error"


# ---- What a speaker was asked goes to Activity ----


async def test_a_speakers_request_is_logged_and_the_apps_is_not(hass, house):
    entries = async_capture_events(hass, EVENT_LOGBOOK_ENTRY)
    await say(hass, "is the front door locked", house.robin)
    await hass.async_block_till_done()
    assert entries == []
    device_id = speaker(hass, "Kitchen")
    await say(hass, "Is the front door locked?", device_id=device_id)
    await hass.async_block_till_done()
    assert [e.data for e in entries] == [{
        "name": "Voice", "domain": "hearthside_voice",
        "message": "Kitchen: Is the front door locked? \u2014 The front door is locked and closed.",
    }]
    # From a satellite, the entry names its entity, which is how the app's Activity finds it.
    satellite = speaker(hass, "Office", satellite=True)
    await say(hass, "close the blinds", satellite_id=satellite)
    await hass.async_block_till_done()
    assert entries[-1].data == {
        "name": "Voice", "domain": "hearthside_voice", "entity_id": "assist_satellite.office_speaker",
        "message": "Office: close the blinds \u2014 Closing the 2 Office blinds.",
    }


# ---- Rule 3: the lock and the alarm are never exposed ----

EXPOSED = "binary_sensor.hearthside_voice_exposed"


async def test_the_exposure_check(hass, house):
    state = hass.states.get(EXPOSED)
    assert state.state == "off"
    assert state.attributes["device_class"] == "problem"
    assert state.attributes["friendly_name"] == "Voice exposure problem"
    assert state.attributes["entities"] == []
    async_expose_entity(hass, "conversation", LOCK, True)
    await hass.async_block_till_done()
    state = hass.states.get(EXPOSED)
    assert state.state == "on" and state.attributes["entities"] == [LOCK]
    async_expose_entity(hass, "conversation", LOCK, False)
    await hass.async_block_till_done()
    assert hass.states.get(EXPOSED).state == "off"


async def test_an_exposed_alarm_in_the_registry_is_found_every_ten_minutes(hass, house):
    entry = er.async_get(hass).async_get_or_create("alarm_control_panel", "alarm_panel", "partition0",
                                                    suggested_object_id="house_alarm")
    await hass.async_block_till_done()
    assert hass.states.get(EXPOSED).state == "off"
    async_expose_entity(hass, "conversation", entry.entity_id, True)
    await hass.async_block_till_done()
    assert hass.states.get(EXPOSED).attributes["entities"] == [entry.entity_id]
    # And it is still found at the next round, ten minutes on.
    async_fire_time_changed(hass, dt_util.utcnow() + timedelta(minutes=11))
    await hass.async_block_till_done()
    assert hass.states.get(EXPOSED).state == "on"


async def test_the_alarms_switches_and_scenes_count_and_its_sensors_dont(hass, house):
    """A panel's scene can turn the alarm off and a switch can force-arm it: exposed, they are a problem
    like the panel itself. The panel's door and window sensors only report, so they may be exposed."""
    panel_entry = MockConfigEntry(domain="alarm_panel")
    panel_entry.add_to_hass(hass)
    registry = er.async_get(hass)

    def add(domain, object_id):
        return registry.async_get_or_create(domain, "alarm_panel", object_id, config_entry=panel_entry,
                                            suggested_object_id=object_id).entity_id

    add("alarm_control_panel", "house_alarm_test")
    scene, switch, zone = add("scene", "panel_wake_up_scene"), add("switch", "house_alarm_force_arm"), \
        add("binary_sensor", "zone4_back_door_test")
    other = registry.async_get_or_create("switch", "onvis", "office_outlet", suggested_object_id="office_outlet").entity_id
    await hass.async_block_till_done()
    # Home Assistant exposes new switches and scenes by default; start with them hidden.
    for entity_id in (scene, switch):
        async_expose_entity(hass, "conversation", entity_id, False)
    for entity_id in (zone, other):
        async_expose_entity(hass, "conversation", entity_id, True)
    await hass.async_block_till_done()
    assert hass.states.get(EXPOSED).state == "off"
    for entity_id in (scene, switch):
        async_expose_entity(hass, "conversation", entity_id, True)
    await hass.async_block_till_done()
    state = hass.states.get(EXPOSED)
    assert state.state == "on" and state.attributes["entities"] == sorted([scene, switch])


# ---- Settings ----


async def test_reload_keeps_the_last_good_settings(hass, house):
    path = Path(hass.config.config_dir) / "hearthside_voice.yaml"
    path.write_text("blinds:\n  office: [light.not_a_cover]\n")
    with pytest.raises(Exception, match="not a cover"):
        await hass.services.async_call("hearthside_voice", "reload", {}, blocking=True)
    said, _, _ = await say(hass, "close the office blinds")
    assert said == "Closing the 2 Office blinds."


# ---- Music: searched on Spotify, played on the room's speakers ----


class FakeSpotifySignIn:
    """Home Assistant's Spotify sign-in (an OAuth2Session), with a token that is always fresh."""

    token = {"access_token": "test-token"}

    async def async_ensure_token_valid(self):
        return None


@pytest.fixture
def spotify(hass):
    """Connects a made-up Spotify to the test house: its entry loaded, with the sign-in. Set back to
    not loaded after, or the test Home Assistant tries to unload the real integration."""
    entries = []

    def connect():
        entry = MockConfigEntry(domain="spotify", entry_id="spotifyentry", state=ConfigEntryState.LOADED)
        entry.add_to_hass(hass)
        entry.runtime_data = type("SpotifyData", (), {"session": FakeSpotifySignIn()})()
        entries.append(entry)
        return entry

    yield connect
    for entry in entries:
        entry.mock_state(hass, ConfigEntryState.NOT_LOADED)


def answer(**kinds):
    def item(kind, name, ident, artists=()):
        found = {"type": kind, "name": name, "id": ident, "uri": f"spotify:{kind}:{ident}"}
        if kind in ("track", "album"):
            found["artists"] = [{"id": a, "name": n} for a, n in artists]
        return found
    return {f"{kind}s": {"items": [item(kind, *entry) for entry in entries]} for kind, entries in kinds.items()}


ORDINARY = answer(track=[("Ordinary", "ord", [("warren", "Alex Warren")])], artist=[("Ordinary Boys", "boys")])


def played(house):
    return [(c["entity_id"], c["media_content_type"], c["media_content_id"], c["enqueue"])
            for c in house.called("media_player.play_media")]


async def test_play_a_song_in_a_room(hass, house, spotify, aioclient_mock):
    spotify()
    aioclient_mock.get(SPOTIFY_SEARCH, json=ORDINARY)
    said, mark, response = await say(hass, "Play ordinary in the living room", house.robin)
    assert said == "Playing Ordinary by Alex Warren in the Living Room."
    assert played(house) == [(LIVING, "spotify://track", "spotify://spotifyentry/spotify:track:ord", "replace")]
    assert mark == {"room": "living_room"}
    assert ids(response) == [LIVING]
    # Spotify was asked with Home Assistant's own sign-in, for every kind.
    (method, url, _, headers), = aioclient_mock.mock_calls
    assert url.query["q"] == "ordinary" and url.query["type"] == "track,artist,album,playlist"
    assert headers["Authorization"] == "Bearer test-token"
    # Only the media player's services: nothing else moved.
    assert set(house.everything_called()) == {"media_player.play_media"}


@pytest.mark.parametrize("sentence", [
    "play ordinary in the living room", "can you play ordinary in the living room",
    "please play me ordinary on the living room", "play ordinary in the Living Room on Spotify",
])
async def test_the_ways_to_ask_for_music(hass, house, spotify, aioclient_mock, sentence):
    spotify()
    aioclient_mock.get(SPOTIFY_SEARCH, json=ORDINARY)
    said, _, _ = await say(hass, sentence, house.robin)
    assert said == "Playing Ordinary by Alex Warren in the Living Room."


async def test_a_room_with_two_speakers_plays_on_both(hass, house, spotify, aioclient_mock):
    spotify()
    aioclient_mock.get(SPOTIFY_SEARCH, json=ORDINARY)
    said, _, response = await say(hass, "play ordinary in the kitchen", house.robin)
    assert said == "Playing Ordinary by Alex Warren in the Kitchen."
    assert house.called("media_player.join") == [{"entity_id": KITCHEN, "group_members": [KITCHEN_2]}]
    assert played(house)[0][0] == KITCHEN
    assert ids(response) == [KITCHEN, KITCHEN_2]


async def test_a_speaker_grouped_with_another_room_leaves_it_first(hass, house, spotify, aioclient_mock):
    spotify()
    aioclient_mock.get(SPOTIFY_SEARCH, json=ORDINARY)
    hass.states.async_set(LIVING, "playing", {"friendly_name": "Living Room", "group_members": [KITCHEN, LIVING]})
    await say(hass, "play ordinary in the living room", house.robin)
    assert house.called("media_player.unjoin") == [{"entity_id": LIVING}]
    assert played(house)[0][0] == LIVING


async def test_play_everywhere(hass, house, spotify, aioclient_mock):
    spotify()
    aioclient_mock.get(SPOTIFY_SEARCH, json=ORDINARY)
    said, _, _ = await say(hass, "play ordinary everywhere", house.robin)
    assert said == "Playing Ordinary by Alex Warren everywhere."
    assert house.called("media_player.join") == [{"entity_id": LIVING, "group_members": [KITCHEN, KITCHEN_2, ARC]}]


async def test_an_artist_plays_their_songs(hass, house, spotify, aioclient_mock):
    spotify()
    drake = ("drake", "Drake")
    aioclient_mock.get(SPOTIFY_SEARCH, params={"q": 'artist:"Drake"', "type": "track", "limit": "10"},
                       json=answer(track=[("Hotline Bling", "bling", [drake]), ("God's Plan", "plan", [drake])]))
    aioclient_mock.get(SPOTIFY_SEARCH, json=answer(track=[("Hotline Bling", "bling", [drake])], artist=[("Drake", "drake")]))
    said, _, _ = await say(hass, "play drake in the kitchen", house.robin)
    assert said == "Playing songs by Drake in the Kitchen."
    assert [(c[2], c[3]) for c in played(house)] == [
        ("spotify://spotifyentry/spotify:track:bling", "replace"), ("spotify://spotifyentry/spotify:track:plan", "add")]


async def test_a_name_with_in_that_is_not_a_room_is_all_music(hass, house, spotify, aioclient_mock):
    spotify()
    aioclient_mock.get(SPOTIFY_SEARCH, json=answer(track=[("Stuck in the Middle with You", "stuck", [])]))
    device_id = speaker(hass, "Living Room")
    said, _, _ = await say(hass, "play stuck in the middle with you", device_id=device_id)
    assert said == "Playing Stuck in the Middle with You in the Living Room."
    (_, url, _, _), = aioclient_mock.mock_calls
    assert url.query["q"] == "stuck in the middle with you"


async def test_no_room_said_and_here_has_no_speaker_asks(hass, house):
    # Robin is in the Office, which has no speaker. Spotify is not asked.
    said, mark, response = await say(hass, "play ordinary", house.robin)
    assert said == "Which room?"
    assert response["response_type"] == "query_answer"
    assert {"label": "Kitchen", "say": "play ordinary in the kitchen"} in mark["choices"]
    assert house.everything_called() == {}
    said, _, _ = await say(hass, "play ordinary in the office", house.robin)
    assert said == "The Office has no speaker. Which room?"


async def test_play_the_music_goes_on_with_what_was_playing(hass, house):
    said, _, _ = await say(hass, "play the music in the bedroom", house.robin)
    assert said == "Playing in the Primary Bedroom."
    assert house.called("media_player.media_play") == [{"entity_id": ARC}]
    assert not house.called("media_player.play_media")


async def test_when_spotify_cant_be_asked(hass, house, spotify, aioclient_mock):
    said, _, _ = await say(hass, "play ordinary in the kitchen", house.robin)
    assert said == "Spotify isn't connected to the house."
    spotify()
    aioclient_mock.get(SPOTIFY_SEARCH, json=answer(track=[]))
    said, _, _ = await say(hass, "play zzqx in the kitchen", house.robin)
    assert said == "I couldn't find zzqx on Spotify."
    aioclient_mock.clear_requests()
    aioclient_mock.get(SPOTIFY_SEARCH, status=429)
    said, _, _ = await say(hass, "play ordinary in the kitchen", house.robin)
    assert said == "Spotify is busy. Try again in a minute."
    assert house.everything_called() == {}


# ---- Music for Claude: a tool in the "Device control" tool set ----


async def claude_tools(hass, context=None):
    """The "Device control" tool set as Home Assistant's Anthropic agent gets it."""
    from homeassistant.helpers import llm

    assert await async_setup_component(hass, "llm", {})
    return await llm.async_get_api(hass, llm.LLM_API_ASSIST, llm.LLMContext(
        platform="anthropic", context=context or Context(), language="en", assistant="conversation",
        device_id=None))


async def test_claude_can_play_music(hass, house, spotify, aioclient_mock):
    from homeassistant.helpers.llm import ToolInput

    for player in (LIVING, KITCHEN, KITCHEN_2, ARC):
        async_expose_entity(hass, "conversation", player, True)
    api = await claude_tools(hass, house.robin)
    tool = next(t for t in api.tools if t.name == "hearthside_voice__play_music")
    assert "Living Room, Kitchen, Primary Bedroom" in tool.description
    assert "hearthside_voice__play_music" in api.api_prompt
    spotify()
    aioclient_mock.get(SPOTIFY_SEARCH, json=answer(playlist=[("Relaxing Jazz", "jazz")]))
    result = await api.async_call_tool(ToolInput(
        "hearthside_voice__play_music", {"query": "relaxing jazz playlist", "room": "Living Room"}))
    assert result.data["speech"]["plain"]["speech"] == "Playing the playlist Relaxing Jazz in the Living Room."
    assert played(house) == [(LIVING, "spotify://playlist", "spotify://spotifyentry/spotify:playlist:jazz", "replace")]
    (_, url, _, _), = aioclient_mock.mock_calls
    assert url.query["q"] == "relaxing jazz" and url.query["type"] == "playlist"


async def test_claude_gets_no_music_tool_unless_every_speaker_is_exposed(hass, house):
    for player in (LIVING, KITCHEN, KITCHEN_2):
        async_expose_entity(hass, "conversation", player, True)
    async_expose_entity(hass, "conversation", ARC, False)
    api = await claude_tools(hass)
    assert "hearthside_voice__play_music" not in [t.name for t in api.tools]
