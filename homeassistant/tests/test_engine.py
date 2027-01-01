"""The presence rules, ported from the app's tests (HomeLogicTests and WidgetTests) and extended."""
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
import yaml

from engine import (
    HOME, DoorUnlock, Engine, EntityState, Layout, Placement, Reading, Rules, Settings, Status, Steadiness,
    Timings, arrival_status, away, run_start,
)

ROOT = Path(__file__).resolve().parents[1]
LAYOUT = Layout(json.loads((ROOT / "custom_components" / "hearthside_presence" / "layout.json").read_text()))
SETTINGS = Settings.from_dict(yaml.safe_load((ROOT / "hearthside_presence.yaml").read_text()))
RULES = Rules(SETTINGS, LAYOUT)
T = Timings()
t0 = datetime.fromtimestamp(1_800_000_000, tz=timezone.utc)
ROBIN, MORGAN = SETTINGS.people


def secs(s):
    return t0 + timedelta(seconds=s)


def minutes(m):
    return t0 + timedelta(minutes=m)


def phone(floor, area=None, feet=20, at=0):
    return Reading("phone", floor, area, feet, secs(at))


def watch(floor, area=None, feet=20, at=0):
    return Reading("watch", floor, area, feet, secs(at))


def room(rid):
    return RULES.room(rid)


def floor(fid):
    return Placement(fid, None)


def lookup(states):
    """states: entity id -> state, or (state, last_changed[, attributes])."""
    def get(entity_id):
        v = states.get(entity_id)
        if v is None:
            return None
        if isinstance(v, str):
            return EntityState(v, t0)
        return EntityState(v[0], v[1], v[2] if len(v) > 2 else {})
    return get


# MARK: - Settings and layout


def test_the_settings_file_loads():
    assert [p.key for p in SETTINGS.people] == ["robin", "morgan"]
    assert ROBIN.devices[0].tracker == "device_tracker.robin_s_iphone_bermuda_tracker"
    assert SETTINGS.timings.gone_for == 120
    assert SETTINGS.presence["living_room"].startswith("binary_sensor.living_room")
    # Every room in the settings is one of the app's.
    assert all(LAYOUT.floor_of(r) for r in SETTINGS.presence)
    assert LAYOUT.floor_of(SETTINGS.front_door_room) == "parlor"


def test_unknown_timings_are_refused():
    with pytest.raises(ValueError):
        Settings.from_dict({"timings": {"gone_fro": 1}, "front_door": {"operator": "sensor.x"}})


def test_matches_floors_by_name_and_alias():
    assert LAYOUT.floor_matching("First Floor") == "parlor"
    assert LAYOUT.floor_matching("Parlor Floor") == "parlor"
    assert LAYOUT.floor_matching("Second Floor") == "bedroom"
    assert LAYOUT.floor_matching("third_floor") == "top"
    assert LAYOUT.floor_matching("Basement") is None


# MARK: - Who's home (WhereaboutsTests)


def read(device, area, floor_name, distance="10.2"):
    return RULES.reading(device, lookup({device.area: area, device.floor: floor_name, device.distance: distance}))


def test_reads_bermuda_with_home_assistants_names():
    d = ROBIN.devices[0]
    r = read(d, "Office", "Third Floor")
    assert (r.floor_id, r.area_room_id, r.distance) == ("top", "office", 10.2)
    # Home Assistant's Master Bedroom is the Primary Bedroom, and its First Floor the Parlor Floor.
    assert read(d, "Master Bedroom", "Second Floor").area_room_id == "primary_bedroom"
    assert read(d, "Master Bedroom", "Second Floor").floor_id == "bedroom"
    assert read(d, "Dining Room", "First Floor").floor_id == "parlor"
    assert read(d, "unknown", "unknown").floor_id is None
    assert read(d, "unavailable", "unavailable").floor_id is None


def test_an_alias_on_two_floors_takes_the_devices_floor():
    d = ROBIN.devices[1]
    assert read(d, "Hall", "Third Floor").area_room_id == "hall_3"
    assert read(d, "Hall", "Second Floor").area_room_id == "hall_2"
    assert read(d, "Bath", "Second Floor").area_room_id == "bath_2"
    assert read(d, "Bath", "Third Floor").area_room_id == "bath_3"


def test_bluetooth_gives_the_floor_and_the_presence_sensor_the_room():
    assert RULES.place([phone("top", "office")], {"playroom", "kitchen"}, None, set()) == room("playroom")


def test_a_room_without_a_sensor_gives_the_floor_only():
    assert RULES.place([phone("top", "office")], {"kitchen"}, None, set()) == floor("top")


def test_with_two_rooms_occupied_the_person_stays_put():
    readings, occupied = [phone("top", "office")], {"office", "playroom"}
    assert RULES.place(readings, occupied, room("playroom"), set()) == room("playroom")
    assert RULES.place(readings, occupied, floor("bedroom"), set()) == floor("top")


def test_a_room_someone_else_is_in_leaves_the_other_one():
    assert RULES.place([phone("top", "office")], {"office", "playroom"}, None, {"office"}) == room("playroom")


def test_the_only_occupied_room_isnt_given_to_a_second_person():
    assert RULES.place([phone("parlor", "dining_room")], {"kitchen"}, None, {"kitchen"}) == floor("parlor")


def test_someone_settled_in_a_room_without_a_sensor_isnt_given_a_room_someone_else_walked_into():
    morgan = [phone("parlor", "dining_room")]
    assert RULES.place(morgan, {"kitchen", "entry_hall"}, floor("parlor"), {"kitchen"}) == floor("parlor")
    robin = [phone("parlor", "dining_room")]
    assert RULES.place(robin, {"entry_hall"}, room("kitchen"), set()) == room("entry_hall")
    assert RULES.place(morgan, {"entry_hall"}, floor("parlor"), {"entry_hall"}) == floor("parlor")
    assert RULES.place(morgan, {"kitchen"}, floor("parlor"), set()) == room("kitchen")


def test_someone_arriving_takes_the_room_that_came_on_not_the_one_someone_unknown_has_been_in():
    up = [phone("top", "office")]
    assert RULES.place(up, {"hall_3", "playroom"}, room("hall_2"), set(), {"playroom"}) == room("hall_3")
    assert RULES.place(up, {"hall_3", "playroom"}, room("hall_2"), set()) == floor("top")
    assert RULES.place(up, {"hall_3", "playroom"}, floor("top"), set(), {"playroom"}) == floor("top")


def test_right_by_the_proxy_means_the_proxys_room():
    assert RULES.place([phone("top", "office", feet=3)], {"office", "playroom"}, None, set()) == room("office")


def test_a_watch_on_the_nightstand_doesnt_move_its_owner():
    readings = [phone("top", "office", feet=10, at=0), watch("bedroom", "primary_bedroom", feet=1.6, at=-440)]
    assert RULES.place(readings, {"office"}, None, set()) == room("office")


def test_the_worn_watch_wins_unless_the_phone_is_much_fresher():
    occupied = {"office", "primary_bedroom"}
    assert RULES.best_device([phone("top", at=0), watch("bedroom", at=-30)], occupied).kind == "watch"
    assert RULES.best_device([phone("top", at=0), watch("bedroom", at=-300)], occupied).kind == "phone"
    assert RULES.best_device([phone("top", at=0), watch(None, at=10)], occupied).kind == "phone"


def test_when_bluetooth_drops_out_the_person_is_held_while_their_room_is_occupied():
    lost = [phone(None), watch(None)]
    assert RULES.place(lost, {"office"}, room("office"), set()) == room("office")
    assert RULES.place(lost, set(), room("office"), set()) == HOME
    assert RULES.place(lost, {"office"}, floor("top"), set()) == HOME


def test_a_move_has_to_hold_for_two_readings():
    steady = Steadiness(2)
    steady.update(room("kitchen"), t0, first_since=secs(-600))
    assert steady.current == room("kitchen") and steady.since == secs(-600)
    steady.update(floor("parlor"), secs(1))
    assert steady.current == room("kitchen") and steady.is_pending
    steady.update(room("kitchen"), secs(2))
    assert steady.current == room("kitchen") and not steady.is_pending
    steady.update(room("dining_room"), secs(10))
    steady.update(room("dining_room"), secs(11))
    assert steady.current == room("kitchen")
    steady.update(room("dining_room"), secs(12))
    assert steady.current == room("dining_room") and steady.since == secs(10)


def test_someone_just_in_is_in_the_entry_hallway():
    door = RULES.door_reading(t0)
    assert RULES.place([phone(None), door], {"entry_hall", "playroom"}, None, set()) == room("entry_hall")
    assert RULES.place([phone(None), door], {"entry_hall"}, None, {"entry_hall"}) == room("entry_hall")
    assert RULES.place([phone("top", "office", feet=3, at=30), door], {"entry_hall", "office"}, None, set()) == room("office")


# MARK: - Front door arrivals (ArrivalTests)


def status(person, home, changed, unlocks, now, **kw):
    return arrival_status(person, home, changed, unlocks, now, T, **kw)


def test_a_fingerprint_means_home_before_the_phone_catches_up():
    s = status("morgan", False, minutes(-60), [DoorUnlock("morgan", t0)], minutes(1))
    assert s == Status(True, t0, True)
    later = status("morgan", True, minutes(4), [DoorUnlock("morgan", t0)], minutes(5))
    assert later.got_home == t0


def test_leaving_after_the_fingerprint_means_away():
    assert not status("morgan", False, minutes(90), [DoorUnlock("morgan", t0)], minutes(100)).is_home


def test_the_door_alone_holds_for_ten_minutes():
    unlocks = [DoorUnlock("morgan", t0)]
    assert status("morgan", False, minutes(-60), unlocks, minutes(9)).is_home
    assert not status("morgan", False, minutes(-60), unlocks, minutes(11)).is_home
    assert status("morgan", False, minutes(-60), unlocks, minutes(11), seen=True).is_home


def test_each_fingerprint_is_an_arrival():
    s = status("robin", True, minutes(-5 * 24 * 60), [DoorUnlock("robin", t0)], minutes(2))
    assert s == Status(True, t0, True)
    assert status("robin", True, minutes(-30), [], t0) == Status(True, minutes(-30), False)


def test_arriving_together_only_one_opens_the_door():
    unlocks = [DoorUnlock("morgan", t0)]
    assert not status("robin", False, minutes(-60), unlocks, minutes(1)).is_home
    assert status("robin", True, minutes(1), unlocks, minutes(2)) == Status(True, t0, True)
    long_home = minutes(-5 * 24 * 60)
    assert status("robin", True, long_home, unlocks, minutes(2), devices_came_home=[minutes(0.5)]).got_home == t0
    assert status("robin", True, long_home, unlocks, minutes(41), devices_came_home=[minutes(40)]).got_home == long_home


def after_locking(lost, now, in_room=False, unlocks=(), came_home=()):
    return status("robin", True, minutes(-5 * 24 * 60), [DoorUnlock("robin", minutes(-180))] + list(unlocks), now,
                  devices_came_home=list(came_home), lost_since=lost, still_in_room=in_room,
                  locked_from_outside=[t0])


def test_locking_the_door_and_bluetooth_losing_them_means_they_left():
    lost = secs(40)
    assert after_locking(lost, lost + timedelta(seconds=60)).is_home
    assert after_locking(lost, lost + timedelta(seconds=121)) == away(t0)
    assert after_locking(None, lost + timedelta(seconds=300)).is_home


def test_only_losing_bluetooth_around_the_lock_counts():
    assert after_locking(minutes(10), minutes(15)).is_home
    assert after_locking(minutes(-30), minutes(15)).is_home
    assert after_locking(t0, minutes(5), in_room=True).is_home


def test_coming_back_after_leaving():
    lost = secs(30)
    own = after_locking(lost, minutes(42), unlocks=[DoorUnlock("robin", minutes(40))])
    assert own == Status(True, minutes(40), True)
    together = after_locking(lost, minutes(42), unlocks=[DoorUnlock("morgan", minutes(40))], came_home=[minutes(40.5)])
    assert together == Status(True, minutes(40), True)


# MARK: - The whole house (Engine)


def house(extra=None, at=None):
    """Both people heard on the Third Floor by the Office proxy, the Office's sensor on."""
    at = at or minutes(-30)
    states = {}
    for p in SETTINGS.people:
        for d in p.devices:
            states[d.tracker] = ("home", at)
            states[d.area] = ("Office", at)
            states[d.floor] = ("Third Floor", at)
            states[d.distance] = ("12", at)
        states[p.person] = ("home", minutes(-600))
    for rid, sensor in SETTINGS.presence.items():
        states[sensor] = ("off", minutes(-600))
    states.update(extra or {})
    return states


def lose(states, person, at):
    for d in person.devices:
        states[d.tracker] = ("not_home", at)
        states[d.area] = ("unknown", at)
        states[d.floor] = ("unknown", at)
        states[d.distance] = ("unknown", at)
    return states


def test_bluetooth_decides_home_not_the_gps():
    engine = Engine(SETTINGS, LAYOUT)
    states = lose(house(), ROBIN, minutes(-5))
    states[ROBIN.person] = ("home", minutes(-900))   # the GPS stuck on home
    result, _ = engine.update(lookup(states), t0)
    assert not result.people["robin"].is_home
    assert result.people["robin"].place == "away"
    assert result.people["robin"].since == minutes(-5)
    assert result.people["morgan"].is_home


def test_a_short_dropout_isnt_leaving():
    engine = Engine(SETTINGS, LAYOUT)
    states = lose(house(), ROBIN, secs(-30))
    result, wake = engine.update(lookup(states), t0)
    assert result.people["robin"].is_home
    # It looks again when the two minutes are up.
    assert wake == secs(-30 + 120)
    result, _ = engine.update(lookup(states), wake)
    assert not result.people["robin"].is_home


def test_with_no_tracker_reading_the_person_entity_decides():
    engine = Engine(SETTINGS, LAYOUT)
    states = house()
    for d in ROBIN.devices:
        states[d.tracker] = ("unavailable", t0)
    states[ROBIN.person] = ("not_home", minutes(-20))
    result, _ = engine.update(lookup(states), t0)
    assert not result.people["robin"].is_home


def test_places_two_people_in_two_rooms_and_steadies_moves():
    engine = Engine(SETTINGS, LAYOUT)
    office, playroom = SETTINGS.presence["office"], SETTINGS.presence["playroom"]
    states = house({office: ("on", minutes(-20)), playroom: ("on", minutes(-20))})
    # Robin is right by the proxy, so he is in the Office; Morgan takes the other room.
    states[ROBIN.devices[0].distance] = ("3", minutes(-30))
    states[ROBIN.devices[1].distance] = ("3", minutes(-30))
    result, _ = engine.update(lookup(states), t0)
    assert result.people["robin"].place == "office"
    assert result.people["robin"].floor_id == "top"
    assert result.people["robin"].room_since == minutes(-20)
    assert result.people["robin"].source == "bluetooth"
    assert result.people["morgan"].place == "playroom"
    assert result.others_rooms == []
    # Morgan goes down to the Kitchen: the move waits two seconds over two readings.
    kitchen = SETTINGS.presence["kitchen"]
    for d in MORGAN.devices:
        states[d.area], states[d.floor] = ("Dining Room", secs(1)), ("First Floor", secs(1))
    states[playroom], states[kitchen] = ("off", secs(1)), ("on", secs(1))
    result, wake = engine.update(lookup(states), secs(1))
    assert result.people["morgan"].place == "playroom"
    assert wake == secs(3.1)
    result, _ = engine.update(lookup(states), wake)
    assert result.people["morgan"].place == "kitchen"
    assert result.people["morgan"].floor_id == "parlor"
    assert result.people["morgan"].room_since == secs(1)


def test_a_floor_without_an_occupied_room_is_home_on_that_floor():
    engine = Engine(SETTINGS, LAYOUT)
    result, _ = engine.update(lookup(house()), t0)
    assert result.people["robin"].place == "home"
    assert result.people["robin"].floor_id == "top"


def test_others_are_rooms_nobody_tracked_accounts_for():
    engine = Engine(SETTINGS, LAYOUT)
    office, kitchen, living = (SETTINGS.presence[r] for r in ("office", "kitchen", "living_room"))
    states = lose(lose(house({office: ("on", minutes(-20)), kitchen: ("on", minutes(-5)),
                              living: ("on", minutes(-5))}), ROBIN, minutes(-30)), MORGAN, minutes(-30))
    result, _ = engine.update(lookup(states), t0)
    assert result.others_rooms == ["kitchen", "living_room", "office"]   # plan order
    assert result.others_count == 3


def test_a_fingerprint_puts_them_in_the_entry_hallway_then_bluetooth_takes_over():
    engine = Engine(SETTINGS, LAYOUT)
    hall = SETTINGS.presence["entry_hall"]
    states = lose(house({hall: ("on", t0)}), MORGAN, minutes(-120))
    engine.door_event("Morgan Hale", "keypad", t0)
    result, _ = engine.update(lookup(states), secs(5))
    a = result.people["morgan"]
    assert (a.is_home, a.since, a.by_door, a.place, a.source) == (True, t0, True, "entry_hall", "door")
    # Ten minutes on with her phone never heard, she isn't home.
    result, _ = engine.update(lookup(states), minutes(11))
    assert not result.people["morgan"].is_home


def test_leaving_through_the_door():
    engine = Engine(SETTINGS, LAYOUT)
    states = house()
    engine.door_event("One-Touch Lock", "keypad", t0)
    lose(states, ROBIN, secs(20))
    states[ROBIN.person] = ("home", minutes(-900))
    result, _ = engine.update(lookup(states), minutes(3))
    assert not result.people["robin"].is_home
    # Left when the last sign of him went: Bluetooth losing his devices just after the lock.
    assert result.people["robin"].since == secs(20)


def test_guests_with_their_own_code_count_until_the_door_is_locked_from_outside():
    engine = Engine(SETTINGS, LAYOUT)
    engine.door_event("Cleaner", "keypad", t0)
    engine.door_event("Manual Unlock", "manual", secs(5))      # opened from inside: not a guest
    engine.door_event("Keypad", "keypad", secs(6))             # no name: not a guest
    engine.door_event("Robin Hale", "remote", secs(7))     # from the app: not a guest
    result, _ = engine.update(lookup(house()), minutes(5))
    assert result.guests == {"Cleaner": t0}
    assert result.others_count == 1
    engine.door_event("One-Touch Lock", "keypad", minutes(180))
    result, _ = engine.update(lookup(house()), minutes(181))
    assert result.guests == {}


def test_the_code_of_someone_who_gives_theirs_out_is_a_guest_not_them():
    raw = yaml.safe_load((ROOT / "hearthside_presence.yaml").read_text())
    raw["people"]["robin"]["code_given_out"] = True
    engine = Engine(Settings.from_dict(raw), LAYOUT)
    hall = SETTINGS.presence["entry_hall"]
    states = lose(house({hall: ("on", t0)}), ROBIN, minutes(-120))
    engine.door_event("Robin Hale", "keypad", t0, with_code=True)
    result, _ = engine.update(lookup(states), secs(5))
    assert not result.people["robin"].is_home
    assert result.guests == {"Robin's code": t0}
    # His fingerprint (or an unlock of no known kind) is him.
    engine.door_event("Robin Hale", "keypad", minutes(1))
    result, _ = engine.update(lookup(states), secs(65))
    assert result.people["robin"].is_home
    # Someone else's code is still them.
    engine.door_event("Morgan Hale", "keypad", minutes(2), with_code=True)
    result, _ = engine.update(lookup(lose(states, MORGAN, minutes(-120))), secs(125))
    assert result.people["morgan"].is_home


def test_a_guest_never_seen_leaving_is_forgotten_after_guest_max():
    engine = Engine(SETTINGS, LAYOUT)
    engine.door_event("Babysitter", "keypad", t0)
    result, wake = engine.update(lookup(house()), minutes(1))
    assert "Babysitter" in result.guests
    assert wake <= t0 + timedelta(seconds=T.guest_max)
    result, _ = engine.update(lookup(house()), t0 + timedelta(seconds=T.guest_max + 1))
    assert result.guests == {}


def test_history_replayed_in_order_drops_guests_who_left():
    engine = Engine(SETTINGS, LAYOUT)
    for name, method, at in [("Cleaner", "keypad", minutes(-300)), ("One-Touch Lock", "keypad", minutes(-100)),
                             ("Babysitter", "keypad", minutes(-30))]:
        engine.door_event(name, method, at)
    result, _ = engine.update(lookup(house()), t0)
    assert list(result.guests) == ["Babysitter"]


def test_changing_a_timing_changes_the_rules():
    # The point of the settings file: a new gone_for takes effect without new code.
    states = lose(house(), ROBIN, secs(-100))
    assert Engine(SETTINGS, LAYOUT).update(lookup(states), t0)[0].people["robin"].is_home
    data = yaml.safe_load((ROOT / "hearthside_presence.yaml").read_text())
    data["timings"]["gone_for"] = 60
    engine = Engine(SETTINGS, LAYOUT)
    engine.reconfigure(Settings.from_dict(data))
    assert not engine.update(lookup(states), t0)[0].people["robin"].is_home


def test_run_start_skips_the_restart():
    rows = [("home", secs(0)), ("not_home", secs(100)), ("unavailable", secs(500)), ("not_home", secs(510))]
    assert run_start(rows, "not_home") == secs(100)
    assert run_start(rows, "home") is None
    assert run_start([("on", secs(5))], "on") == secs(5)
    assert run_start([], "on") is None
