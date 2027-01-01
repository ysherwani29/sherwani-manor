"""The alerts in hearthside_alerts.yaml, run as automations in a real (test) Home Assistant. The
push integration's send action is replaced by a recorder: nothing is sent.

Needs pytest-homeassistant-custom-component:
    uv run --no-project --python 3.13 --with pytest-homeassistant-custom-component --with pyyaml pytest tests
"""
import asyncio
import re
from datetime import timedelta
from pathlib import Path

import pytest

pytest.importorskip("pytest_homeassistant_custom_component")

import yaml  # noqa: E402
from homeassistant.const import EVENT_HOMEASSISTANT_STARTED  # noqa: E402
from homeassistant.core import CoreState  # noqa: E402
from homeassistant.setup import async_setup_component  # noqa: E402
from homeassistant.util import dt as dt_util  # noqa: E402
from pytest_homeassistant_custom_component.common import (  # noqa: E402
    async_fire_time_changed,
    async_mock_service,
)

import custom_components.hearthside_push as hearthside_push  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parent
ALERTS = yaml.safe_load((ROOT / "hearthside_alerts.yaml").read_text())
DOORBELL = "event.front_doorbell_chime"
# The switch a Google Home automation turns on when the doorbell is pressed.
RANG = "input_boolean.doorbell_rang"
HELPERS = {"input_boolean": {"doorbell_rang": {"name": "Doorbell rang"}}}


def stamp(when) -> str:
    """A time as an event entity gives it."""
    return when.isoformat(timespec="milliseconds")


@pytest.fixture
async def sent(hass):
    """Home Assistant with the alerts loaded; gives the calls made to hearthside_push.send."""
    calls = async_mock_service(hass, "hearthside_push", "send")
    hass.states.async_set(DOORBELL, "unknown", {"event_types": ["ring"], "event_type": None})
    assert await async_setup_component(hass, "input_boolean", HELPERS)
    assert await async_setup_component(hass, "automation", {"automation": ALERTS})
    await hass.async_block_till_done()
    yield calls
    # Let any alert still in its pause finish, so nothing is left running.
    await later(hass, 60)
    # And stop their triggers: newer test Home Assistants fail a test that leaves the arm reminder's
    # 10 pm timer behind.
    await hass.services.async_call("automation", "turn_off", {"entity_id": "all"}, blocking=True)
    await hass.async_block_till_done()


async def settle(hass):
    """Lets an alert run as far as its pause. (Waiting for it to finish would take the pause's real ten seconds.)"""
    for _ in range(50):
        await asyncio.sleep(0)


async def later(hass, seconds):
    """Moves Home Assistant's clock on, ending any pause that is over by then."""
    async_fire_time_changed(hass, dt_util.utcnow() + timedelta(seconds=seconds))
    await hass.async_block_till_done()


async def soon(hass, seconds):
    """Moves the clock on without waiting for a running alert's pause (which `later` does, for real)."""
    async_fire_time_changed(hass, dt_util.utcnow() + timedelta(seconds=seconds))
    await settle(hass)


def ring(hass, when=None, old="unknown"):
    if old is not None:
        hass.states.async_set(DOORBELL, old)
    hass.states.async_set(DOORBELL, stamp(when or dt_util.utcnow()), {"event_types": ["ring"], "event_type": "ring"})


async def press(hass):
    """The doorbell is pressed and Google Home turns the switch on."""
    await hass.services.async_call("input_boolean", "turn_on", {"entity_id": RANG}, blocking=True)


# ---- The file itself ----


def test_every_alert_has_its_own_id_and_name():
    ids = [alert["id"] for alert in ALERTS]
    assert len(set(ids)) == len(ids)
    # The alerts to the app, and voice's announcements on the speakers.
    assert all((alert["id"].startswith("hearthside_alert_") and alert["alias"].startswith("Alert: "))
               or (alert["id"].startswith("hearthside_voice_") and alert["alias"].startswith("Voice: "))
               for alert in ALERTS)


def sends():
    """Every hearthside_push.send in the file, with the alert it belongs to."""
    for alert in ALERTS:
        for step in alert["actions"]:
            if step.get("action") == "hearthside_push.send":
                yield alert["id"], step["data"]


def test_every_send_is_one_the_push_integration_accepts():
    found = list(sends())
    assert found
    for _, data in found:
        hearthside_push.SEND(dict(data))


def test_every_kind_and_link_is_one_the_app_knows():
    # The app picks a notification's buttons from its kind and its screen from its link; a name
    # it does not know gets neither.
    push = (REPO / "app/Hearthside/Model/Push.swift").read_text()
    kinds = re.search(r"enum PushKind[^{]*\{\s*case ([a-z, ]+)", push).group(1).replace(" ", "").split(",")
    links = re.findall(r'case \w+ = "([a-z-]+)"', (REPO / "app/Hearthside/Model/AppLink.swift").read_text())
    assert "doorbell" in kinds and "camera" in links
    for alert, data in sends():
        assert data["kind"] in kinds, alert
        # A link that is worked out when the alert runs: every answer it can give is checked.
        for link in re.findall(r"'([a-z-]+)'", data["link"]) if "{" in data["link"] else [data["link"]]:
            # Neither of the links that make the app act: a notification's tap never unlocks the
            # door or turns the alarm off.
            assert link in links and link not in ("unlock", "alarm-off"), alert


# ---- The doorbell ----


async def test_a_ring_tells_everyone_at_once(hass, sent):
    ring(hass)
    await settle(hass)
    assert len(sent) == 1
    assert sent[0].data == {
        "title": "Front door", "message": "Someone is at the door", "kind": "doorbell", "link": "camera",
        "urgency": "time-sensitive", "image": "camera.front_doorbell", "expires": 300,
    }
    # Nobody is named, so it goes to everyone; each phone's own Doorbell switch is the push integration's job.
    assert "to" not in sent[0].data


async def test_the_first_ring_after_a_restart_counts(hass, sent):
    # The doorbell has no state after a restart ("unknown") until it is next pressed.
    assert hass.states.get(DOORBELL).state == "unknown"
    ring(hass, old=None)
    await settle(hass)
    assert len(sent) == 1


async def test_an_old_ring_coming_back_does_not_ring_again(hass, sent):
    # The Nest connection drops and returns with the time of a ring from this morning.
    hass.states.async_set(DOORBELL, "unavailable")
    hass.states.async_set(DOORBELL, stamp(dt_util.utcnow() - timedelta(hours=3)))
    await settle(hass)
    assert sent == []


async def test_losing_the_doorbell_is_not_a_ring(hass, sent):
    ring(hass, when=dt_util.utcnow() - timedelta(hours=1))
    for state in ("unavailable", "unknown", "not a time"):
        hass.states.async_set(DOORBELL, state)
        await settle(hass)
    assert sent == []


async def test_two_presses_in_a_row_are_one_visit(hass, sent):
    now = dt_util.utcnow()
    ring(hass, when=now)
    await settle(hass)
    ring(hass, when=now + timedelta(seconds=3), old=None)
    await settle(hass)
    assert len(sent) == 1

    # Ten seconds on, a press is a new visit.
    await later(hass, 11)
    ring(hass, old=None)
    await settle(hass)
    assert len(sent) == 2


async def test_something_else_about_the_doorbell_changing_is_not_a_ring(hass, sent):
    ring(hass)
    await settle(hass)
    await later(hass, 11)
    state = hass.states.get(DOORBELL)
    hass.states.async_set(DOORBELL, state.state, {**state.attributes, "friendly_name": "Front Door doorbell"})
    await settle(hass)
    assert len(sent) == 1


# ---- The doorbell, told by Google Home ----


async def test_google_home_turning_the_switch_on_is_a_ring(hass, sent):
    assert hass.states.get(RANG).state == "off"
    await press(hass)
    await settle(hass)
    assert len(sent) == 1
    assert sent[0].data["kind"] == "doorbell" and sent[0].data["link"] == "camera"
    assert "to" not in sent[0].data


async def test_the_switch_turns_itself_off_for_the_next_ring(hass, sent):
    await press(hass)
    await settle(hass)
    assert hass.states.get(RANG).state == "on"
    await soon(hass, 3)
    assert hass.states.get(RANG).state == "off"

    # Past the first visit's ten seconds, a press is a new visit.
    await later(hass, 11)
    await press(hass)
    await settle(hass)
    assert len(sent) == 2


async def test_a_press_the_alert_ignored_does_not_leave_the_switch_on(hass, sent):
    await press(hass)
    await settle(hass)
    await soon(hass, 3)
    assert hass.states.get(RANG).state == "off"
    # Pressed again within the same visit: no second notification...
    await press(hass)
    await settle(hass)
    assert len(sent) == 1
    # ...and the switch still goes off, or no later ring would be heard.
    await soon(hass, 3)
    assert hass.states.get(RANG).state == "off"
    await later(hass, 11)
    await press(hass)
    await settle(hass)
    assert len(sent) == 2


async def test_a_ring_told_both_ways_is_one_notification(hass, sent):
    # Google's own event and the Google Home automation both arrive for one press.
    await press(hass)
    await settle(hass)
    ring(hass, old=None)
    await settle(hass)
    assert len(sent) == 1


async def test_turning_the_switch_off_is_not_a_ring(hass, sent):
    await hass.services.async_call("input_boolean", "turn_off", {"entity_id": RANG}, blocking=True)
    hass.states.async_set(RANG, "unavailable")
    hass.states.async_set(RANG, "off")
    await settle(hass)
    assert sent == []


async def test_a_switch_left_on_by_a_restart_is_turned_off_without_ringing(hass):
    calls = async_mock_service(hass, "hearthside_push", "send")
    assert await async_setup_component(hass, "input_boolean", HELPERS)
    hass.states.async_set(DOORBELL, "unknown")
    await hass.services.async_call("input_boolean", "turn_on", {"entity_id": RANG}, blocking=True)
    # The alerts load before Home Assistant has started, as after a real restart.
    hass.set_state(CoreState.not_running)
    assert await async_setup_component(hass, "automation", {"automation": ALERTS})
    await hass.async_block_till_done()
    assert hass.states.get(RANG).state == "on"
    hass.set_state(CoreState.running)
    hass.bus.async_fire(EVENT_HOMEASSISTANT_STARTED)
    await hass.async_block_till_done()
    assert hass.states.get(RANG).state == "off"
    assert calls == []


# ---- Who unlocked the front door ----

UNLOCKED = "hearthside_presence_front_door_unlocked"


async def unlock(hass, name, person, method, guest=False, others=("robin", "morgan")):
    hass.bus.async_fire(UNLOCKED, {
        "name": name, "person": person, "guest": guest, "method": method,
        "others": [o for o in others if o != person], "at": dt_util.utcnow().isoformat(),
    })
    await hass.async_block_till_done()


async def test_an_unlock_tells_everyone_else_who_and_how(hass, sent):
    await unlock(hass, "Morgan", "morgan", "fingerprint")
    assert len(sent) == 1
    assert sent[0].data == {
        "to": ["robin"], "title": "Front door", "message": "Morgan unlocked the front door with her fingerprint",
        "kind": "unlocked", "link": "door", "expires": 600,
    }


async def test_the_words_for_each_way_in(hass, sent):
    await unlock(hass, "Morgan", "morgan", "code")
    await unlock(hass, "Robin", "robin", "fingerprint")
    await unlock(hass, "Robin", "robin", None)
    await unlock(hass, "Keypad", None, "code")
    await unlock(hass, "Robin's code", None, "code")    # a code he gives out: him too
    await unlock(hass, "Cleaner", None, "code", guest=True)
    assert [(c.data["message"], c.data["kind"], c.data["to"]) for c in sent] == [
        ("Morgan unlocked the front door with her code", "unlocked", ["robin"]),
        ("Robin unlocked the front door with his fingerprint", "unlocked", ["morgan"]),
        ("Robin unlocked the front door", "unlocked", ["morgan"]),
        ("Someone unlocked the front door with a code", "unlocked", ["robin", "morgan"]),
        ("Someone unlocked the front door with a code", "unlocked", ["robin", "morgan"]),
        ("Cleaner unlocked the front door with their code", "guest", ["robin", "morgan"]),
    ]


# ---- The doorbell on the voice speakers ----

SATELLITE = "assist_satellite.kitchen_speaker"


@pytest.fixture
async def announced(hass, sent):
    """The alerts loaded, with nobody home and no speaker; gives the calls to assist_satellite.announce."""
    calls = async_mock_service(hass, "assist_satellite", "announce")
    for key in ("robin", "morgan"):
        hass.states.async_set(f"binary_sensor.{key}_home", "off")
    hass.states.async_set("sensor.others_home", "0")
    return calls


def test_the_announcement_rings_with_the_doorbell_alert():
    voice = next(a for a in ALERTS if a["id"] == "hearthside_voice_doorbell_announcement")
    doorbell = next(a for a in ALERTS if a["id"] == "hearthside_alert_doorbell")
    assert voice["triggers"] == doorbell["triggers"]
    assert voice["conditions"][0] == {"and": doorbell["conditions"]}


async def test_a_ring_is_announced_on_every_speaker_when_someone_is_home(hass, announced):
    hass.states.async_set(SATELLITE, "idle")
    hass.states.async_set("assist_satellite.office_speaker", "idle")
    hass.states.async_set("binary_sensor.morgan_home", "on")
    await press(hass)
    await settle(hass)
    assert [call.data for call in announced] == [{
        "entity_id": ["assist_satellite.kitchen_speaker", "assist_satellite.office_speaker"],
        "message": "Someone is at the front door",
    }]


async def test_a_guest_home_alone_hears_it_too(hass, announced):
    hass.states.async_set(SATELLITE, "idle")
    hass.states.async_set("sensor.others_home", "1")
    ring(hass)
    await settle(hass)
    assert len(announced) == 1


async def test_nothing_is_announced_to_an_empty_house_or_with_no_speaker(hass, announced):
    hass.states.async_set(SATELLITE, "idle")
    await press(hass)
    await settle(hass)
    assert announced == []          # nobody home
    await later(hass, 15)
    hass.states.async_remove(SATELLITE)
    hass.states.async_set("binary_sensor.robin_home", "on")
    ring(hass)
    await settle(hass)
    assert announced == []          # no speaker


# ---- The alarm ----

ALARM = "alarm_control_panel.house_alarm"
FIRE = "binary_sensor.house_alarm_fire_alarm"
SMOKE = "binary_sensor.zone20_second_floor_smoke"
CO = "binary_sensor.zone16_first_floor_co"
HEAT = "binary_sensor.zone19_kitchen_heat"
BACK_DOOR = "binary_sensor.zone4_back_door"
WINDOW = "binary_sensor.zone7_kitchen_right_window"
GLASS = "binary_sensor.zone10_living_room_glass"
LAUNDRY = "binary_sensor.zone17_laundry_leak"
BOILER = "binary_sensor.zone11_boiler_leak"
COLD = "binary_sensor.zone14_basement_cold"


def alert(name):
    return next(a for a in ALERTS if a["id"] == f"hearthside_alert_{name}")


def watched(name):
    """Every entity an alert's triggers watch."""
    found = []
    for trigger in alert(name)["triggers"]:
        ids = trigger.get("entity_id", [])
        found += [ids] if isinstance(ids, str) else ids
    return found


@pytest.fixture
async def house(hass, sent):
    """The alerts loaded, with the alarm off and every zone quiet."""
    hass.states.async_set(ALARM, "disarmed")
    for name in ("alarm", "water", "cold"):
        for entity in watched(name):
            if entity != ALARM:
                hass.states.async_set(entity, "off")
    for entity in alert("alarm")["variables"]["openings"]:
        hass.states.async_set(entity, "off")
    await hass.async_block_till_done()
    yield sent
    # Whatever the alarm's alert is still waiting on is let finish, without waiting for real.
    await told(hass)
    await minute(hass)


async def told(hass):
    """Lets the alarm's alert take its moment for the sensors to catch up, and send."""
    await settle(hass)
    await soon(hass, 4)


async def minute(hass):
    """Ends the alert's minute, in which anything more is the same alarm."""
    await soon(hass, 61)


def test_the_alarms_zones_are_the_apps():
    # The app names each zone and says what kind it is (HouseConfig.alarmZones); the alerts name
    # them again here. Every detector and leak sensor the app knows is watched, under the same name.
    config = (REPO / "app/Hearthside/Model/HouseConfig.swift").read_text()
    app = {}
    for entity, name, kind in re.findall(r'AlarmZone\(entityId: "?(\w[\w.]*)"?, name: "([^"]+)", kind: \.(\w+)', config):
        if entity == "alarmFrontDoor":
            entity = re.search(r'static let alarmFrontDoor = "([^"]+)"', config).group(1)
        app.setdefault(kind, {})[entity] = name
    assert len(sum((list(zones) for zones in app.values()), [])) == 22
    variables = alert("alarm")["variables"]
    assert variables["smoke_zones"] == app["smoke"]
    assert variables["co_zones"] == app["carbonMonoxide"]
    assert variables["heat_zones"] == app["heat"]
    assert variables["openings"] == app["opening"]
    assert variables["other_zones"] == {**app["glassBreak"], **app["motion"]}
    detectors = [*app["smoke"], *app["carbonMonoxide"], *app["heat"]]
    assert sorted(watched("alarm")) == sorted([ALARM, FIRE, "binary_sensor.house_alarm_co_alarm", *detectors])
    assert sorted(watched("water")) == sorted(app["water"])
    assert sorted(alert("water")["variables"]["water_zones"]) == sorted(app["water"])
    assert watched("cold") == list(app["lowTemperature"])
    # The reminder reads the same doors and windows.
    assert alert("arm_reminder")["variables"]["openings"] == app["opening"]


def test_the_reminder_is_at_the_time_the_app_says():
    alarm = (REPO / "app/Hearthside/Model/Alarm.swift").read_text()
    hour, minute = re.search(r"reminderStart = \(hour: (\d+), minute: (\d+)\)", alarm).groups()
    assert alert("arm_reminder")["triggers"] == [{"trigger": "time", "at": f"{int(hour):02}:{int(minute):02}:00"}]


def test_no_alert_does_anything_to_the_alarm():
    # The alerts only tell. Arming and turning the alarm off are the app's, with its own checks.
    text = (ROOT / "hearthside_alerts.yaml").read_text()
    assert "alarm_control_panel." not in re.sub(r"alarm_control_panel\.house_alarm", "", text)
    for found in ALERTS:
        for step in found["actions"]:
            assert step.get("action", "hearthside_push.send") in (
                "hearthside_push.send", "input_boolean.turn_off", "assist_satellite.announce"), found["id"]


def alarms(house):
    """What was sent, leaving out the notes that the alarm was armed or turned off."""
    return [call for call in house if call.data["kind"] != "armed"]


async def test_the_alarm_going_off_says_what_is_open(hass, house):
    hass.states.async_set(ALARM, "armed_away")
    hass.states.async_set(BACK_DOOR, "on")
    hass.states.async_set(ALARM, "pending")
    await told(hass)
    assert alarms(house) == []              # the entry delay alone tells nobody
    hass.states.async_set(ALARM, "triggered")
    await told(hass)
    house = alarms(house)
    assert len(house) == 1
    assert house[0].data == {
        "title": "Alarm going off", "message": "Back door is open", "kind": "alarm", "link": "door",
        "urgency": "time-sensitive",
    }
    assert "to" not in house[0].data


async def test_the_words_for_what_set_it_off(hass, house):
    async def goes_off(*on):
        for entity in on:
            hass.states.async_set(entity, "on")
        hass.states.async_set(ALARM, "triggered")
        await told(hass)
        said = (alarms(house)[-1].data["title"], alarms(house)[-1].data["message"])
        for entity in on:
            hass.states.async_set(entity, "off")
        hass.states.async_set(ALARM, "disarmed")
        await minute(hass)
        return said

    assert await goes_off(BACK_DOOR, WINDOW) == ("Alarm going off", "Back door, Kitchen right window are open")
    assert await goes_off(GLASS) == ("Alarm going off", "Living room glass break")
    assert await goes_off() == ("Alarm going off", "Check the house")
    assert await goes_off(FIRE) == ("Fire alarm", "The alarm panel is sounding")
    assert await goes_off("binary_sensor.house_alarm_co_alarm") == ("Carbon monoxide alarm", "The alarm panel is sounding")
    assert await goes_off(HEAT) == ("Heat detected", "Kitchen heat sensor")
    assert await goes_off(CO, BACK_DOOR) == ("Carbon monoxide detected", "1st floor CO detector")
    assert len(alarms(house)) == 7
    # Each was turned off afterwards, and that is told too.
    assert [call.data["title"] for call in house if call.data["kind"] == "armed"] == ["Alarm off"] * 7


async def test_smoke_is_told_once_however_the_panel_reports_it(hass, house):
    # The detector, the panel's fire flag and the panel's state all change for one fire, with the
    # alarm off.
    hass.states.async_set(SMOKE, "on")
    await settle(hass)
    hass.states.async_set(FIRE, "on")
    hass.states.async_set(ALARM, "triggered")
    await told(hass)
    assert len(alarms(house)) == 1
    assert (alarms(house)[0].data["title"], alarms(house)[0].data["message"]) == ("Smoke detected", "2nd floor smoke detector")
    assert alarms(house)[0].data["urgency"] == "time-sensitive" and alarms(house)[0].data["kind"] == "alarm"
    # A second detector within the minute is the same alarm; a new one later is told.
    hass.states.async_set("binary_sensor.zone22_third_floor_smoke", "on")
    await told(hass)
    assert len(alarms(house)) == 1
    await minute(hass)
    for entity in (SMOKE, FIRE, "binary_sensor.zone22_third_floor_smoke"):
        hass.states.async_set(entity, "off")
    hass.states.async_set(ALARM, "disarmed")
    await settle(hass)
    hass.states.async_set(SMOKE, "on")
    await told(hass)
    assert len(alarms(house)) == 2


async def test_a_detector_coming_back_is_not_an_alarm_but_an_alarm_found_sounding_is(hass, house):
    hass.states.async_set(SMOKE, "unavailable")
    hass.states.async_set(SMOKE, "on")
    await told(hass)
    assert house == []
    hass.states.async_set(ALARM, "unavailable")
    hass.states.async_set(ALARM, "triggered")
    await told(hass)
    assert len(house) == 1 and house[0].data["title"] == "Smoke detected"


async def changes(hass, *states):
    for state in states:
        hass.states.async_set(ALARM, state)
        await settle(hass)


def said(house):
    return [(call.data["title"], call.data["message"]) for call in house]


async def test_arming_and_turning_off_are_told(hass, house):
    # With the exit delay (Away), and straight to armed (Home, as the panel does it).
    await changes(hass, "arming", "armed_away")
    assert house[0].data == {
        "title": "Armed Away", "message": "The alarm is on", "kind": "armed", "link": "door", "expires": 600,
    }
    assert "to" not in house[0].data and "urgency" not in house[0].data
    # Turned off through the entry delay, as when someone comes home.
    await changes(hass, "pending", "disarmed")
    await changes(hass, "armed_home", "disarmed")
    assert said(house) == [
        ("Armed Away", "The alarm is on"), ("Alarm off", "The alarm was turned off"),
        ("Armed Home", "The alarm is on"), ("Alarm off", "The alarm was turned off"),
    ]


async def test_arming_says_what_is_open(hass, house):
    hass.states.async_set(WINDOW, "on")
    await changes(hass, "armed_home", "disarmed")
    hass.states.async_set(BACK_DOOR, "on")
    await changes(hass, "arming", "armed_away")
    assert said(house) == [
        ("Armed Home", "The alarm is on. Kitchen right window is open"),
        ("Alarm off", "The alarm was turned off"),
        ("Armed Away", "The alarm is on. 2 doors and windows are open"),
    ]


async def test_what_is_not_arming_or_turning_off_is_not_told(hass, house):
    # Cancelled during the exit delay: it was never on.
    await changes(hass, "arming", "disarmed")
    # The alarm lost and found again, off or on, as when the integration is reloaded.
    await changes(hass, "unavailable", "disarmed", "armed_home", "unavailable", "armed_home", "unknown", "armed_home")
    assert said(house) == [("Armed Home", "The alarm is on")]
    # Found already off after being lost while on: nobody is known to have turned it off.
    await changes(hass, "unavailable", "disarmed")
    assert len(house) == 1


async def test_an_alarm_that_went_off_and_is_turned_off_is_told_once_each(hass, house):
    # As a real panel reports it: after going off it passes through armed on its way to off.
    await changes(hass, "armed_home")
    hass.states.async_set(BACK_DOOR, "on")
    await changes(hass, "pending", "triggered")
    await told(hass)
    await changes(hass, "armed_home", "disarmed")
    assert said(house) == [
        ("Armed Home", "The alarm is on"), ("Alarm going off", "Back door is open"), ("Alarm off", "The alarm was turned off"),
    ]
    assert [call.data["kind"] for call in house] == ["armed", "alarm", "armed"]


async def test_a_leak_says_where(hass, house):
    hass.states.async_set(LAUNDRY, "on")
    hass.states.async_set(BOILER, "on")
    await hass.async_block_till_done()
    assert [(c.data["title"], c.data["message"]) for c in house] == [
        ("Water detected", "Laundry"), ("Water detected", "Boiler room · Basement"),
    ]
    assert house[0].data == {
        "title": "Water detected", "message": "Laundry", "kind": "water", "link": "door",
        "urgency": "time-sensitive", "expires": 21600,
    }
    # Dry again says nothing, and neither does a sensor coming back wet from a lost connection.
    hass.states.async_set(LAUNDRY, "off")
    hass.states.async_set(BOILER, "unavailable")
    hass.states.async_set(BOILER, "on")
    await hass.async_block_till_done()
    assert len(house) == 2


async def test_a_cold_basement_is_told(hass, house):
    hass.states.async_set(COLD, "on")
    await hass.async_block_till_done()
    assert [c.data for c in house] == [{
        "title": "Low temperature", "message": "Basement · pipes could freeze", "kind": "water", "link": "door",
        "expires": 21600,
    }]


# ---- The reminder to arm ----


async def ten_pm(hass, night=0):
    """Moves Home Assistant's clock to the next 10 pm by its own time zone, or to one `night` nights after it."""
    now = dt_util.now()
    at = now.replace(hour=22, minute=0, second=0, microsecond=0)
    if at <= now:
        at += timedelta(days=1)
    async_fire_time_changed(hass, at + timedelta(days=night))
    await hass.async_block_till_done()


def people(hass, robin="on", morgan="on", others="0"):
    hass.states.async_set("binary_sensor.robin_home", robin)
    hass.states.async_set("binary_sensor.morgan_home", morgan)
    hass.states.async_set("sensor.others_home", others)


async def test_at_ten_pm_an_alarm_still_off_is_a_reminder(hass, house):
    people(hass)
    await ten_pm(hass)
    assert [c.data for c in house] == [{
        "title": "Alarm is off", "message": "Arm it for the night?", "kind": "arm", "link": "arm-home",
        "expires": 9000,
    }]
    assert "to" not in house[0].data


@pytest.mark.parametrize("state", ["armed_home", "armed_away", "armed_night", "arming", "pending", "triggered", "unavailable"])
async def test_no_reminder_unless_the_alarm_is_off(hass, house, state):
    people(hass)
    hass.states.async_set(ALARM, state)
    # An alarm going off is told by its own alert, which is let finish first.
    await told(hass)
    await minute(hass)
    await ten_pm(hass)
    assert [c for c in house if c.data["kind"] == "arm"] == []


async def test_the_reminder_says_what_is_open(hass, house):
    people(hass)
    hass.states.async_set(WINDOW, "on")
    await ten_pm(hass)
    assert house[-1].data["message"] == "Arm it for the night? Kitchen right window is open."
    hass.states.async_set(BACK_DOOR, "on")
    await ten_pm(hass, night=1)
    assert house[-1].data["message"] == "Arm it for the night? 2 doors and windows are open."
    assert len(house) == 2


async def test_with_nobody_home_the_reminder_offers_away(hass, house):
    people(hass, robin="off", morgan="off")
    await ten_pm(hass)
    assert (house[-1].data["message"], house[-1].data["link"]) == ("Nobody is home. Arm it?", "arm-away")
    # A guest in the house, or a sensor with no reading, counts as someone home.
    for night, kwargs in enumerate(({"others": "1"}, {"morgan": "unavailable"}, {"robin": "on"}), start=1):
        people(hass, **{"robin": "off", "morgan": "off", **kwargs})
        await ten_pm(hass, night)
        assert (house[-1].data["message"], house[-1].data["link"]) == ("Arm it for the night?", "arm-home"), kwargs
    # With no presence sensors at all it still reminds.
    for entity in ("binary_sensor.robin_home", "binary_sensor.morgan_home", "sensor.others_home"):
        hass.states.async_remove(entity)
    await ten_pm(hass, night=4)
    assert house[-1].data["link"] == "arm-home" and len(house) == 5
