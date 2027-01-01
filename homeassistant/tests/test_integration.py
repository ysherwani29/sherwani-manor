"""The integration in a real (test) Home Assistant: setup, entities, timers and reload.

Needs pytest-homeassistant-custom-component; the engine's own tests (test_engine.py) don't:
    uv run --python 3.13 --with pytest-homeassistant-custom-component --with pyyaml pytest tests
"""
import shutil
from datetime import timedelta
from pathlib import Path

import pytest

pytest.importorskip("pytest_homeassistant_custom_component")

from homeassistant.setup import async_setup_component  # noqa: E402
from pytest_homeassistant_custom_component.common import async_fire_time_changed  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]


@pytest.fixture(autouse=True)
def auto_enable_custom_integrations(enable_custom_integrations):
    yield


def heard(hass, name, area="Office", floor="Third Floor", feet="12"):
    hass.states.async_set(f"device_tracker.{name}_bermuda_tracker", "home")
    hass.states.async_set(f"sensor.{name}_area", area)
    hass.states.async_set(f"sensor.{name}_floor", floor)
    hass.states.async_set(f"sensor.{name}_distance", feet)


def lost(hass, name):
    hass.states.async_set(f"device_tracker.{name}_bermuda_tracker", "not_home")
    for part in ("area", "floor", "distance"):
        hass.states.async_set(f"sensor.{name}_{part}", "unknown")


async def setup(hass, code_given_out=False):
    path = Path(hass.config.config_dir) / "hearthside_presence.yaml"
    shutil.copy(ROOT / "hearthside_presence.yaml", path)
    if code_given_out:
        path.write_text(path.read_text().replace("    # code_given_out: true", "    code_given_out: true"))
    heard(hass, "robin_s_iphone", feet="3")
    heard(hass, "robin_s_apple_watch", feet="3")
    heard(hass, "morgan_s_iphone", feet="12")
    hass.states.async_set("binary_sensor.office_presence", "on")
    hass.states.async_set("binary_sensor.kitchen_presence", "on")
    hass.states.async_set("person.robin_hale", "home")
    assert await async_setup_component(hass, "hearthside_presence", {"hearthside_presence": {}})
    await hass.async_block_till_done()


async def test_creates_the_entities(hass):
    await setup(hass)
    home = hass.states.get("binary_sensor.robin_home")
    assert home.state == "on"
    assert home.attributes["by_door"] is False
    place = hass.states.get("sensor.robin_place")
    assert place.state == "office"
    assert place.attributes["floor_id"] == "top"
    assert place.attributes["source"] == "bluetooth"
    # Both are on the Third Floor; Robin, right by the proxy, holds the Office, so Morgan is on the floor only.
    assert hass.states.get("sensor.morgan_place").state == "home"
    others = hass.states.get("sensor.others_home")
    assert others.state == "1"
    assert others.attributes["rooms"] == ["kitchen"]
    assert others.attributes["guests"] == []


async def test_away_two_minutes_after_bluetooth_loses_every_device(hass, freezer):
    await setup(hass)
    lost(hass, "robin_s_iphone")
    lost(hass, "robin_s_apple_watch")
    await hass.async_block_till_done()
    assert hass.states.get("binary_sensor.robin_home").state == "on"
    freezer.tick(timedelta(seconds=125))
    async_fire_time_changed(hass)
    await hass.async_block_till_done()
    assert hass.states.get("binary_sensor.robin_home").state == "off"
    assert hass.states.get("sensor.robin_place").state == "away"


async def test_a_guest_code_counts_as_someone_else(hass):
    await setup(hass)
    hass.states.async_set("sensor.front_door_operator", "Cleaner", {"method": "keypad"})
    await hass.async_block_till_done()
    others = hass.states.get("sensor.others_home")
    assert others.attributes["guests"] == ["Cleaner"]
    assert others.state == "2"


async def test_reload_takes_new_timings_without_a_restart(hass, freezer):
    await setup(hass)
    path = Path(hass.config.config_dir) / "hearthside_presence.yaml"
    path.write_text(path.read_text().replace("gone_for: 120", "gone_for: 30"))
    await hass.services.async_call("hearthside_presence", "reload", blocking=True)
    await hass.async_block_till_done()
    lost(hass, "robin_s_iphone")
    lost(hass, "robin_s_apple_watch")
    await hass.async_block_till_done()
    freezer.tick(timedelta(seconds=35))
    async_fire_time_changed(hass)
    await hass.async_block_till_done()
    assert hass.states.get("binary_sensor.robin_home").state == "off"


async def test_a_broken_settings_file_keeps_the_last_good_one(hass):
    await setup(hass)
    (Path(hass.config.config_dir) / "hearthside_presence.yaml").write_text("timings: {gone_fro: 1}\nfront_door: {operator: x}\n")
    await hass.services.async_call("hearthside_presence", "reload", blocking=True)
    await hass.async_block_till_done()
    assert hass.states.get("binary_sensor.robin_home").state == "on"


async def test_since_survives_a_restart(hass):
    from datetime import datetime, timezone
    from homeassistant.core import State
    from pytest_homeassistant_custom_component.common import mock_restore_cache

    earlier = datetime(2026, 12, 9, 8, 39, tzinfo=timezone.utc)
    mock_restore_cache(hass, [
        State("binary_sensor.robin_home", "on", {"since": earlier.isoformat(), "by_door": False}),
        State("sensor.robin_place", "office", {"room_since": earlier.isoformat()}),
    ])
    await setup(hass)
    assert hass.states.get("binary_sensor.robin_home").attributes["since"] == earlier.isoformat()
    assert hass.states.get("sensor.robin_place").attributes["room_since"] == earlier.isoformat()


async def test_a_restart_does_not_make_someone_just_lost(hass):
    """A restart gives every state a new last_changed. Bluetooth lost Robin an hour ago and he opened
    the door this morning: he must still be away straight after the restart, not home for two more
    minutes."""
    from datetime import datetime, timezone
    from types import SimpleNamespace
    from unittest.mock import patch
    from homeassistant.core import State
    from homeassistant.util import dt as dt_util

    now = dt_util.utcnow()
    hour_ago = now - timedelta(hours=1)
    morning = now - timedelta(hours=5)
    devices = ("robin_s_iphone", "robin_s_apple_watch")

    def history_rows(_hass, _start, _end, entity_ids, **_kw):
        rows = {}
        for d in devices:
            tracker = f"device_tracker.{d}_bermuda_tracker"
            rows[tracker] = [
                State(tracker, "home", last_changed=morning),
                State(tracker, "not_home", last_changed=hour_ago),
                State(tracker, "unavailable", last_changed=now - timedelta(seconds=30)),
                State(tracker, "not_home", last_changed=now),
            ]
        return {k: v for k, v in rows.items() if k in entity_ids}

    def door_rows(_hass, _start, _end, entity_id, *_a, **_kw):
        return {entity_id: [State(entity_id, "Robin Hale", {"method": "keypad"}, last_changed=morning)]}

    shutil.copy(ROOT / "hearthside_presence.yaml", Path(hass.config.config_dir) / "hearthside_presence.yaml")
    for d in devices:
        lost(hass, d)
    heard(hass, "morgan_s_iphone")
    hass.states.async_set("person.robin_hale", "home")  # a GPS fix stuck on home
    recorder = SimpleNamespace(async_add_executor_job=hass.async_add_executor_job)
    with patch("homeassistant.components.recorder.get_instance", return_value=recorder), \
            patch("homeassistant.components.recorder.history.get_significant_states", history_rows), \
            patch("homeassistant.components.recorder.history.state_changes_during_period", door_rows):
        assert await async_setup_component(hass, "hearthside_presence", {"hearthside_presence": {}})
        await hass.async_block_till_done()
    home = hass.states.get("binary_sensor.robin_home")
    assert home.state == "off"
    assert home.attributes["since"] == hour_ago.isoformat()
    assert hass.states.get("sensor.robin_place").state == "away"


# ---- Telling who unlocked the front door ----

OPERATOR = "sensor.front_door_operator"
ICONS = "https://d33mytkkohwnk6.cloudfront.net/app/ActivityFeedIcons/"
PHOTO = "https://d3osa7xy9vsc0q.cloudfront.net/app/UserPhotos/42cfdfef.webp"


def unlocks(hass):
    """The hearthside_presence_front_door_unlocked events fired from now on."""
    from pytest_homeassistant_custom_component.common import async_capture_events

    return async_capture_events(hass, "hearthside_presence_front_door_unlocked")


def operate(hass, name, method="keypad", picture=None):
    attrs = {"method": method}
    if picture:
        attrs["entity_picture"] = picture
    hass.states.async_set(OPERATOR, name, attrs)


async def test_a_fingerprint_unlock_is_told(hass):
    hass.states.async_set(OPERATOR, "Auto Lock", {"method": "autorelock"})
    await setup(hass)
    events = unlocks(hass)
    operate(hass, "Morgan Hale", picture=ICONS + "finger_unlock@3x.png")
    await hass.async_block_till_done()
    assert len(events) == 1
    data = dict(events[0].data)
    assert data.pop("at")
    assert data == {"name": "Morgan", "person": "morgan", "guest": False, "method": "fingerprint",
                    "others": ["robin"]}


async def test_the_yale_action_tells_fingerprint_from_code_behind_a_photo(hass):
    from types import SimpleNamespace
    from unittest.mock import patch
    from homeassistant.util import dt as dt_util

    hass.states.async_set(OPERATOR, "Manual Lock", {"method": "manual"})
    await setup(hass)
    events = unlocks(hass)
    activity = SimpleNamespace(operated_by="Morgan Hale", action="pin_unlock", activity_id="act1",
                               activity_start_time=dt_util.utcnow())
    with patch("custom_components.hearthside_presence.Presence._yale_activity", return_value=activity):
        operate(hass, "Morgan Hale", picture=PHOTO)
        await hass.async_block_till_done()
    assert [(e.data["person"], e.data["method"], e.data["others"]) for e in events] == [("morgan", "code", ["robin"])]


async def test_the_code_of_someone_who_gives_theirs_out_is_a_guest_not_them(hass, freezer):
    from types import SimpleNamespace
    from unittest.mock import patch
    from homeassistant.util import dt as dt_util

    hass.states.async_set(OPERATOR, "Manual Lock", {"method": "manual"})
    await setup(hass, code_given_out=True)
    events = unlocks(hass)
    # Robin comes in by fingerprint (code_given_out): his code is someone else.
    code = SimpleNamespace(operated_by="Robin Hale", action="pin_unlock", activity_id="act1",
                           activity_start_time=dt_util.utcnow())
    with patch("custom_components.hearthside_presence.Presence._yale_activity", return_value=code):
        operate(hass, "Robin Hale", picture=PHOTO)
        await hass.async_block_till_done()
    data = dict(events[0].data)
    assert data.pop("at")
    assert data == {"name": "Robin's code", "person": None, "guest": False, "method": "code",
                    "others": ["robin", "morgan"]}
    assert hass.states.get("sensor.others_home").attributes["guests"] == ["Robin's code"]
    # His fingerprint is still him.
    freezer.tick(timedelta(minutes=5))
    operate(hass, "Manual Lock", method="manual")
    await hass.async_block_till_done()
    finger = SimpleNamespace(operated_by="Robin Hale", action="finger_unlock", activity_id="act2",
                             activity_start_time=dt_util.utcnow())
    with patch("custom_components.hearthside_presence.Presence._yale_activity", return_value=finger):
        operate(hass, "Robin Hale", picture=PHOTO)
        await hass.async_block_till_done()
    assert [(e.data["person"], e.data["method"]) for e in events[1:]] == [("robin", "fingerprint")]


async def test_a_photo_without_the_yale_action_is_an_unlock_of_no_known_kind(hass):
    hass.states.async_set(OPERATOR, "Manual Lock", {"method": "manual"})
    await setup(hass)
    events = unlocks(hass)
    operate(hass, "Robin Hale", picture=PHOTO)
    await hass.async_block_till_done()
    assert [(e.data["person"], e.data["method"]) for e in events] == [("robin", None)]


async def test_only_unlocks_from_outside_are_told(hass):
    hass.states.async_set(OPERATOR, "Auto Lock", {"method": "autorelock"})
    await setup(hass)
    events = unlocks(hass)
    for name, method, picture in [
        ("Manual Unlock", "manual", ICONS + "manual_unlock@3x.png"),
        ("One-Touch Lock", "keypad", ICONS + "one_touch_lock@3x.png"),
        ("Robin Hale", "remote", None),  # from the app
        ("Morgan Hale", "keypad", ICONS + "finger_lock@3x.png"),  # locked with her fingerprint
    ]:
        operate(hass, name, method, picture)
        await hass.async_block_till_done()
    assert events == []


async def test_the_sensor_flipping_back_is_the_same_unlock(hass):
    hass.states.async_set(OPERATOR, "Auto Lock", {"method": "autorelock"})
    await setup(hass)
    events = unlocks(hass)
    for name, method in [("Morgan Hale", "keypad"), ("Manual Unlock", "manual"), ("Morgan Hale", "keypad")]:
        operate(hass, name, method, ICONS + "finger_unlock@3x.png")
        await hass.async_block_till_done()
    assert len(events) == 1


async def test_the_sensor_coming_back_after_a_restart_is_not_an_unlock(hass):
    hass.states.async_set(OPERATOR, "unavailable")
    await setup(hass)
    events = unlocks(hass)
    operate(hass, "Morgan Hale", picture=ICONS + "finger_unlock@3x.png")
    await hass.async_block_till_done()
    assert events == []


async def test_a_guest_code_and_an_unnamed_code_are_told(hass):
    hass.states.async_set(OPERATOR, "Auto Lock", {"method": "autorelock"})
    await setup(hass)
    events = unlocks(hass)
    operate(hass, "Cleaner", picture=ICONS + "pin_unlock@3x.png")
    await hass.async_block_till_done()
    operate(hass, "Keypad", picture=ICONS + "pin_unlock@3x.png")
    await hass.async_block_till_done()
    assert [(e.data["name"], e.data["person"], e.data["guest"], e.data["method"], e.data["others"])
            for e in events] == [
        ("Cleaner", None, True, "code", ["robin", "morgan"]),
        ("Keypad", None, False, "code", ["robin", "morgan"]),
    ]


async def test_the_yale_action_is_read_from_the_yale_integration(hass):
    """The real lookup: the operator sensor's device, the Yale integration's config entry, and its
    activity stream (only when yalexs is installed: add `--with yalexs` to the test command)."""
    from types import SimpleNamespace
    pytest.importorskip("yalexs")
    from homeassistant.helpers import device_registry as dr, entity_registry as er
    from homeassistant.util import dt as dt_util
    from pytest_homeassistant_custom_component.common import MockConfigEntry
    from yalexs.activity import ActivityType

    activity = SimpleNamespace(operated_by="Robin Hale", action="finger_unlock", activity_id="act9",
                               activity_start_time=dt_util.utcnow())
    asked = []

    def latest(device_id, types):
        asked.append((device_id, types))
        return activity

    entry = MockConfigEntry(domain="august")
    entry.add_to_hass(hass)
    entry.runtime_data = SimpleNamespace(activity_stream=SimpleNamespace(get_latest_device_activity=latest))
    device = dr.async_get(hass).async_get_or_create(config_entry_id=entry.entry_id, identifiers={("august", "LOCK1")})
    er.async_get(hass).async_get_or_create("sensor", "august", "LOCK1_lock_operator", suggested_object_id="front_door_operator",
                                           config_entry=entry, device_id=device.id)
    hass.states.async_set(OPERATOR, "Manual Lock", {"method": "manual"})
    await setup(hass)
    events = unlocks(hass)
    operate(hass, "Robin Hale", picture=PHOTO)
    await hass.async_block_till_done()
    assert asked == [("LOCK1", {ActivityType.LOCK_OPERATION})]
    assert [(e.data["person"], e.data["method"]) for e in events] == [("robin", "fingerprint")]
