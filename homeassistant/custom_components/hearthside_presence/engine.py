"""Who is home and where, worked out from Bermuda, the FP2 presence sensors and the front door.

This file has no Home Assistant imports, so its tests run anywhere (see homeassistant/tests). The
integration (__init__.py) feeds it states and front-door events and publishes what it works out.

It is a port of the iOS app's own rules (Whereabouts, Steadiness and Arrivals in the app), which it
replaces. The rules:

Home or away
- Home while a proxy hears one of the person's devices (their Bermuda trackers). Bluetooth drops a phone
  for up to a minute now and then, so they stay home until it has lost every device for `gone_for`.
- The person entity (the Companion app's GPS, which can say home for hours after they've gone) decides
  only when none of their trackers has a reading.

The front door (the Yale lock's operator sensor)
1. Got home. Someone who opens the door from outside (fingerprint or code: method "keypad") has just
   got home. While nothing else says they are home, the door alone holds for `held_for`.
2. Arriving together. Someone whose tracker turns home, or whose phone Bluetooth hears again, within
   `together` of another person's unlock came in with them and got home then.
3. At the door. For `at_door` after getting home through the door, the lock counts as a reading in the
   front door's room, until Bluetooth and the presence sensors take over.
4. Leaving. The door is locked from outside ("One-Touch Lock"), and Bluetooth loses every one of a
   person's devices within `leave_window` of it and hasn't heard them for `gone_for`: they left when
   the door was locked, unless they are still held in a room whose sensor sees someone nobody else
   accounts for.

Which room (one proxy per floor: Bluetooth tells the floor, the presence sensors the room)
1. Which device. One on a floor where a presence sensor sees someone beats one on a floor where none
   does. Then the freshest reading, the watch winning unless the phone's is `watch_margin` fresher.
2. Floor is that device's.
3. Room, from the rooms on that floor whose sensor is on: the room they were already in, if still
   occupied; else the one occupied room nobody else is in (for someone already settled on the floor in
   a room without a sensor, only when it is the floor's only occupied room); else, for someone arriving
   or moving on, the one room that came on lately rather than one where someone unknown has been for
   `unidentified_after`; else the proxy's own room, if it is occupied and the device is within
   `near_proxy_feet`; else the floor only.
4. Holding. When every device is lost, the person stays in their room while its sensor stays on, then
   shows as just home.
5. Steadiness. A new place has to hold for `steady_hold` seconds, over two readings, before the person
   moves there.

Others
- Rooms whose sensor sees someone and where nobody is placed.
- Guests: anyone who opens the door from outside with a named code that isn't one of the people
  (a babysitter, a cleaner), from their unlock until the door is next locked from outside, or for
  `guest_max` at most.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from typing import Callable, Optional

DISTANT_PAST = datetime(1970, 1, 1, tzinfo=timezone.utc)
NO_READING = {"unknown", "unavailable"}


def run_start(history: list, state: str) -> Optional[datetime]:
    """When an entity's current state really began, from its history (oldest first, as
    (state, last_changed) pairs). A restart gives every state a new last_changed, and an entity is
    often unknown or unavailable for a moment around it: those moments are skipped, so a phone Bluetooth
    lost an hour ago still reads as lost an hour ago, not since the restart."""
    since = None
    for value, changed in reversed(history):
        if value in NO_READING:
            continue
        if value != state:
            break
        since = changed
    return since


# MARK: - Inputs


@dataclass(frozen=True)
class EntityState:
    state: str
    last_changed: Optional[datetime] = None
    attributes: dict = field(default_factory=dict)


Lookup = Callable[[str], Optional[EntityState]]


@dataclass(frozen=True)
class Device:
    kind: str  # "phone", "watch", or "door" for the front door read as a device
    name: str  # Bermuda's name: sensor.<name>_area, _floor, _distance; device_tracker.<name>_bermuda_tracker

    @property
    def area(self) -> str:
        return f"sensor.{self.name}_area"

    @property
    def floor(self) -> str:
        return f"sensor.{self.name}_floor"

    @property
    def distance(self) -> str:
        return f"sensor.{self.name}_distance"

    @property
    def tracker(self) -> str:
        return f"device_tracker.{self.name}_bermuda_tracker"


@dataclass(frozen=True)
class Person:
    key: str  # binary_sensor.<key>_home, sensor.<key>_place
    name: str
    person: str  # the person.* entity
    lock_name: Optional[str]
    devices: tuple
    # They come in by fingerprint and give their code in the Yale app to others (family, a sitter):
    # an unlock with their code is someone else, a guest, not them arriving.
    code_given_out: bool = False

    @property
    def code_guest(self) -> str:
        """The guest's name for someone in with this person's code."""
        return f"{self.name}'s code"


@dataclass(frozen=True)
class Timings:
    gone_for: float = 120
    held_for: float = 600
    together: float = 600
    at_door: float = 180
    leave_window: float = 300
    leave_lead: float = 60
    look_back: float = 3 * 24 * 3600
    watch_margin: float = 60
    steady_hold: float = 2
    unidentified_after: float = 60
    guest_max: float = 12 * 3600


@dataclass(frozen=True)
class Settings:
    people: tuple
    presence: dict  # room id -> presence binary_sensor
    lock_operator: str
    front_door_room: str
    timings: Timings = Timings()
    near_proxy_feet: float = 6
    locked_from_outside: str = "One-Touch Lock"
    not_guests: tuple = ("One-Touch Lock", "Keypad", "Unknown")

    def inputs(self) -> set:
        """Every entity whose change can move someone."""
        ids = set(self.presence.values()) | {self.lock_operator}
        for person in self.people:
            ids.add(person.person)
            for d in person.devices:
                ids |= {d.area, d.floor, d.distance, d.tracker}
        return ids

    @staticmethod
    def from_dict(data: dict) -> "Settings":
        """Settings from hearthside_presence.yaml, already parsed."""
        t = data.get("timings") or {}
        known = Timings.__dataclass_fields__
        unknown = set(t) - set(known)
        if unknown:
            raise ValueError(f"unknown timings: {', '.join(sorted(unknown))}")
        people = []
        for key, p in (data.get("people") or {}).items():
            devices = tuple(Device(kind=d["kind"], name=d["name"]) for d in p.get("devices") or [])
            people.append(Person(key=key, name=p.get("name", key.title()), person=p.get("person", f"person.{key}"),
                                 lock_name=p.get("lock_name"), devices=devices,
                                 code_given_out=bool(p.get("code_given_out", False))))
        door = data.get("front_door") or {}
        return Settings(
            people=tuple(people),
            presence=dict(data.get("presence") or {}),
            lock_operator=door["operator"],
            front_door_room=door.get("room", "entry_hall"),
            timings=Timings(**{k: float(v) for k, v in t.items()}),
            near_proxy_feet=float(data.get("near_proxy_feet", 6)),
            locked_from_outside=door.get("locked_from_outside", "One-Touch Lock"),
            not_guests=tuple(door.get("not_guests") or ("One-Touch Lock", "Keypad", "Unknown")),
        )


# MARK: - The house's floors and rooms


def normalize(value: str) -> str:
    out = "".join(c if c.isalnum() else "_" for c in value.lower())
    return "_".join(part for part in out.split("_") if part)


class Layout:
    """Floors and rooms from layout.json, generated from the floor plan with the app's ids."""

    def __init__(self, data: dict):
        self.floors = data["floors"]
        self._room_floor = {r["id"]: f["id"] for f in self.floors for r in f["rooms"]}
        self.room_names = {r["id"]: r["name"] for f in self.floors for r in f["rooms"]}

    def floor_of(self, room_id: str) -> Optional[str]:
        return self._room_floor.get(room_id)

    def floor_matching(self, value: str) -> Optional[str]:
        v = normalize(value)
        for f in self.floors:
            if v in (normalize(f["id"]), normalize(f["name"])) or any(normalize(a) == v for a in f.get("aliases", [])):
                return f["id"]
        return None

    def rooms_matching(self, value: str) -> list:
        """(room id, floor id) for every room with this id or name, then every room with it as an alias."""
        v = normalize(value)
        named = [(r["id"], f["id"]) for f in self.floors for r in f["rooms"]
                 if v in (normalize(r["id"]), normalize(r["name"]))]
        aliased = [(r["id"], f["id"]) for f in self.floors for r in f["rooms"]
                   if any(normalize(a) == v for a in r.get("aliases", []))]
        return named + aliased

    def occupied_rooms(self, floor_id: str, occupied: set) -> list:
        """The occupied rooms on a floor, in the plan's order."""
        for f in self.floors:
            if f["id"] == floor_id:
                return [r["id"] for r in f["rooms"] if r["id"] in occupied]
        return []


# MARK: - Where someone is


@dataclass(frozen=True)
class Placement:
    floor_id: Optional[str] = None
    room_id: Optional[str] = None


HOME = Placement()


@dataclass(frozen=True)
class Reading:
    kind: str
    floor_id: Optional[str]  # None while Bermuda has lost the device
    area_room_id: Optional[str]
    distance: Optional[float]
    updated: Optional[datetime]


def known(value: Optional[str]) -> Optional[str]:
    """A Bermuda value that names a place, or None for unknown, unavailable, home and not_home."""
    if not value:
        return None
    return None if value.lower() in ("unknown", "unavailable", "none", "not_home", "home") else value


def _float(value: Optional[str]) -> Optional[float]:
    try:
        return float(value) if value is not None else None
    except ValueError:
        return None


class Rules:
    """The placing rules, given the layout and settings."""

    def __init__(self, settings: Settings, layout: Layout):
        self.settings = settings
        self.layout = layout

    def room(self, room_id: str) -> Placement:
        return Placement(self.layout.floor_of(room_id), room_id)

    def reading(self, device: Device, get: Lookup) -> Reading:
        area_state, floor_state, dist_state = get(device.area), get(device.floor), get(device.distance)
        area = known(area_state.state if area_state else None)
        floor_value = known(floor_state.state if floor_state else None)
        floor_id = self.layout.floor_matching(floor_value) if floor_value else None
        # An alias can name a room on more than one floor: take the one on the device's floor.
        matches = self.layout.rooms_matching(area) if area else []
        area_room = next((m for m in matches if m[1] == floor_id), matches[0] if matches else None)
        if floor_id is None and area_room:
            floor_id = area_room[1]
        distance = _float(known(dist_state.state if dist_state else None))
        times = [s.last_changed for s in (area_state, dist_state) if s and s.last_changed]
        return Reading(device.kind, floor_id, area_room[0] if area_room else None, distance, max(times) if times else None)

    def door_reading(self, at: datetime) -> Reading:
        room = self.settings.front_door_room
        return Reading("door", self.layout.floor_of(room), room, 0, at)

    def best_device(self, readings: list, occupied: set) -> Optional[Reading]:
        found = [r for r in readings if r.floor_id is not None]
        seen = [r for r in found if self.layout.occupied_rooms(r.floor_id, occupied)]
        pool = seen or found
        if not pool:
            return None
        time = lambda r: r.updated or DISTANT_PAST
        freshest = _last_max(pool, time)
        watches = [r for r in pool if r.kind == "watch"]
        if watches:
            watch = _last_max(watches, time)
            if time(watch) >= time(freshest) - timedelta(seconds=self.settings.timings.watch_margin):
                return watch
        return freshest

    def place(self, readings: list, occupied: set, previous: Optional[Placement], others_rooms: set,
              long_unidentified: set = frozenset()) -> Placement:
        device = self.best_device(readings, occupied)
        if device is None or device.floor_id is None:
            if previous and previous.room_id and previous.room_id in occupied:
                return previous
            return HOME
        floor_id = device.floor_id
        on_floor = self.layout.occupied_rooms(floor_id, occupied)
        if previous and previous.floor_id == floor_id and previous.room_id in on_floor:
            return previous
        # Someone already on this floor in a room without a sensor only takes a room when it is the
        # floor's only occupied one: a second room coming on is more likely someone else moving.
        settled = previous == Placement(floor_id, None)
        free = [r for r in on_floor if r not in others_rooms]
        if len(free) == 1 and (len(on_floor) == 1 or not settled):
            return self.room(free[0])
        if not settled:
            fresh = [r for r in free if r not in long_unidentified]
            if len(fresh) == 1:
                return self.room(fresh[0])
        if (device.area_room_id and device.area_room_id in on_floor and device.distance is not None
                and device.distance <= self.settings.near_proxy_feet):
            return self.room(device.area_room_id)
        return Placement(floor_id, None)


def _last_max(items, key):
    """The last of the largest, as Swift's max(by:) picks."""
    best = None
    for item in items:
        if best is None or key(item) >= key(best):
            best = item
    return best


class Steadiness:
    """Keeps a person's place steady: a new place has to hold for `hold` seconds, over two readings."""

    def __init__(self, hold: float):
        self.hold = hold
        self.current: Optional[Placement] = None
        self.since: Optional[datetime] = None
        self.pending: Optional[Placement] = None
        self.pending_since: Optional[datetime] = None

    @property
    def is_pending(self) -> bool:
        return self.pending is not None

    def update(self, proposed: Placement, now: datetime, first_since: Optional[datetime] = None):
        if self.current is None:
            self.current = proposed
            self.since = first_since
            return
        if proposed == self.current:
            self.pending = None
            self.pending_since = None
        elif proposed == self.pending and self.pending_since is not None:
            if (now - self.pending_since).total_seconds() >= self.hold:
                self.current = proposed
                self.since = self.pending_since
                self.pending = None
                self.pending_since = None
        else:
            self.pending = proposed
            self.pending_since = now


# MARK: - Home or away


@dataclass(frozen=True)
class DoorUnlock:
    person: str  # a person's key
    at: datetime


@dataclass(frozen=True)
class Status:
    is_home: bool
    got_home: Optional[datetime] = None
    by_door: bool = False
    left_at: Optional[datetime] = None


def away(since: Optional[datetime]) -> Status:
    return Status(False, None, False, None if since in (None, DISTANT_PAST) else since)


def arrival_status(person: str, tracked_home: bool, tracked_changed: Optional[datetime], unlocks: list,
                   now: datetime, t: Timings, devices_came_home: list = (), seen: bool = False,
                   lost_since: Optional[datetime] = None, still_in_room: bool = False,
                   locked_from_outside: list = (), gone_for: Optional[float] = None) -> Status:
    """Whether a person is home, and when they got home or left: whatever happened last wins."""
    gone_for = t.gone_for if gone_for is None else gone_for
    unlocks = [u for u in unlocks if u.at <= now]
    own_times = [u.at for u in unlocks if u.person == person]
    own = max(own_times) if own_times else None
    others = [u.at for u in unlocks if u.person != person]

    def door(near: datetime, times: list) -> Optional[datetime]:
        close = [x for x in times if abs((x - near).total_seconds()) <= t.together]
        return max(close) if close else None

    # Every sign of getting home, the door dating any it is close to.
    arrivals = []
    if own:
        arrivals.append((own, True))
    if tracked_home:
        changed = tracked_changed or DISTANT_PAST
        unlock = door(changed, [u.at for u in unlocks])
        arrivals.append((unlock, True) if unlock else (changed, False))
    # Bluetooth comes and goes, so it only counts with someone else's unlock beside it.
    for came in devices_came_home:
        unlock = door(came, others)
        if unlock:
            arrivals.append((unlock, True))

    # Every sign of leaving.
    departures = []
    if not tracked_home:
        departures.append(tracked_changed or DISTANT_PAST)
    if lost_since and not still_in_room and (now - lost_since).total_seconds() >= gone_for:
        locks = [lk for lk in locked_from_outside
                 if lk <= now and lk - timedelta(seconds=t.leave_lead) <= lost_since <= lk + timedelta(seconds=t.leave_window)]
        if locks:
            departures.append(max(locks))

    departure = max(departures) if departures else None
    if not arrivals:
        return away(departure)
    arrival = _last_max(arrivals, lambda a: a[0])
    if departure is not None and departure > arrival[0]:
        return away(departure)
    # The door alone, with nothing else saying they are home, holds for a while.
    if not tracked_home and not seen and (now - arrival[0]).total_seconds() >= t.held_for:
        return away(departure)
    got_home = None if arrival[0] == DISTANT_PAST else arrival[0]
    return Status(True, got_home, got_home is not None and arrival[1])


# MARK: - The whole house


@dataclass
class PersonResult:
    is_home: bool
    since: Optional[datetime]  # when they got home, or when they left
    by_door: bool
    place: str  # a room id, "home" or "away"
    floor_id: Optional[str]
    room_since: Optional[datetime]
    source: Optional[str]  # "bluetooth", "presence" or "door"


@dataclass
class Result:
    people: dict  # key -> PersonResult
    others_rooms: list  # room ids, in plan order
    guests: dict  # name -> since

    @property
    def others_count(self) -> int:
        return len(self.others_rooms) + len(self.guests)


class Engine:
    """Remembers the front door's events and everyone's steady place, and works out the house."""

    def __init__(self, settings: Settings, layout: Layout):
        self.rules = Rules(settings, layout)
        self.steadiness: dict = {}
        self.unlocks: list = []  # DoorUnlock, oldest first
        self.outside_locks: list = []  # datetimes, oldest first
        self.guests: dict = {}  # name -> since
        self.last: Optional[Result] = None

    @property
    def settings(self) -> Settings:
        return self.rules.settings

    def reconfigure(self, settings: Settings, layout: Optional[Layout] = None):
        self.rules = Rules(settings, layout or self.rules.layout)
        for s in self.steadiness.values():
            s.hold = settings.timings.steady_hold

    # Front door

    def door_event(self, name: str, method: Optional[str], at: datetime, with_code: bool = False):
        """A new state of the lock's operator sensor: who worked it, and how. `with_code`: the Yale
        activity says a code opened it, not a fingerprint (the sensor's method is "keypad" for both;
        door.py tells them apart, and can't for history read back after a restart)."""
        if method != "keypad":
            return
        s = self.settings
        if name.casefold() == s.locked_from_outside.casefold():
            if at not in self.outside_locks:
                self.outside_locks = sorted(self.outside_locks + [at])
            # Guests who came in before it have gone out.
            self.guests = {g: since for g, since in self.guests.items() if since > at}
            return
        person = next((p for p in s.people if p.lock_name == name), None)
        if person and person.code_given_out and with_code:
            name, person = person.code_guest, None
        if person:
            unlock = DoorUnlock(person.key, at)
            if unlock not in self.unlocks:
                self.unlocks = sorted(self.unlocks + [unlock], key=lambda u: u.at)
        elif name not in s.not_guests and name.strip():
            if not any(lk > at for lk in self.outside_locks):
                self.guests[name] = at

    def forget_old(self, now: datetime):
        cutoff = now - timedelta(seconds=self.settings.timings.look_back)
        self.unlocks = [u for u in self.unlocks if u.at >= cutoff]
        self.outside_locks = [lk for lk in self.outside_locks if lk >= cutoff]
        guest_cutoff = now - timedelta(seconds=self.settings.timings.guest_max)
        self.guests = {g: since for g, since in self.guests.items() if since >= guest_cutoff}

    # Per person

    def _trackers(self, person: Person, get: Lookup) -> list:
        return [s for s in (get(d.tracker) for d in person.devices) if s is not None]

    def tracked(self, person: Person, get: Lookup, now: datetime):
        """Home by their Bermuda trackers (the person entity only when no tracker has a reading), and
        when that last changed."""
        trackers = [s for s in self._trackers(person, get) if s.state not in NO_READING]
        if not trackers:
            entity = get(person.person)
            if entity is None or entity.state in NO_READING:
                return False, None
            return entity.state == "home", entity.last_changed
        heard = [s for s in trackers if s.state == "home"]
        if heard:
            times = [s.last_changed for s in heard if s.last_changed]
            return True, min(times) if times else None
        times = [s.last_changed for s in trackers if s.last_changed]
        lost = max(times) if times else None
        if lost and (now - lost).total_seconds() < self.settings.timings.gone_for:
            return True, None
        return False, lost

    def trackers_lost_since(self, person: Person, get: Lookup) -> Optional[datetime]:
        trackers = self._trackers(person, get)
        if not trackers or any(s.state == "home" for s in trackers):
            return None
        times = [s.last_changed for s in trackers if s.last_changed]
        return max(times) if times else None

    def lost_since(self, person: Person, get: Lookup) -> Optional[datetime]:
        """When Bluetooth lost the last of a person's devices (by their area and floor), while it has
        lost them all."""
        if not person.devices:
            return None
        latest = None
        for d in person.devices:
            if self.rules.reading(d, get).floor_id is not None:
                return None
            for s in (get(d.area), get(d.floor)):
                if s and s.last_changed and (latest is None or s.last_changed > latest):
                    latest = s.last_changed
        return latest

    def _is_on(self, get: Lookup, entity_id: str) -> bool:
        s = get(entity_id)
        return s is not None and s.state == "on"

    def still_in_room(self, person: Person, get: Lookup, placements: dict) -> bool:
        room = placements.get(person.key, HOME).room_id
        sensor = self.settings.presence.get(room) if room else None
        if not sensor or not self._is_on(get, sensor):
            return False
        return not any(k != person.key and p.room_id == room for k, p in placements.items())

    def status(self, person: Person, get: Lookup, now: datetime, placements: dict):
        home, changed = self.tracked(person, get, now)
        trackers = self._trackers(person, get)
        lost = self.lost_since(person, get)
        status = arrival_status(
            person.key, home, changed, self.unlocks, now, self.settings.timings,
            devices_came_home=[s.last_changed for s in trackers if s.state == "home" and s.last_changed],
            seen=bool(person.devices) and lost is None, lost_since=lost,
            still_in_room=self.still_in_room(person, get, placements),
            locked_from_outside=self.outside_locks)
        return status, changed

    # Everyone

    def update(self, get: Lookup, now: datetime):
        """Works out everyone's place from the current states. Returns the result and when to look
        again (a rule ending with time, or a pending move), if ever."""
        s, t = self.settings, self.settings.timings
        self.forget_old(now)
        placements = {k: st.current for k, st in self.steadiness.items() if st.current is not None}
        occupied = {room for room, sensor in s.presence.items() if self._is_on(get, sensor)}
        cutoff = now - timedelta(seconds=t.unidentified_after)
        long_unidentified = {
            room for room, sensor in s.presence.items()
            if self._is_on(get, sensor) and ((get(sensor).last_changed or DISTANT_PAST) < cutoff)
            and not any(p.room_id == room for p in placements.values())
        }
        rooms = {k: p.room_id for k, p in placements.items() if p.room_id}
        wakes = []
        statuses = {}
        for person in s.people:
            status, changed = self.status(person, get, now, placements)
            statuses[person.key] = (status, changed)
            for lost in (self.lost_since(person, get), self.trackers_lost_since(person, get)):
                if lost:
                    wakes.append(lost + timedelta(seconds=t.gone_for))
            if status.got_home:
                wakes.append(status.got_home + timedelta(seconds=t.held_for))
        sources = {}
        # People already in a room go first, so someone who walks into a new room is placed before
        # anyone who might be given it.
        order = [p for p in s.people if p.key in rooms] + [p for p in s.people if p.key not in rooms]
        for person in order:
            status, _ = statuses[person.key]
            if not status.is_home:
                self.steadiness.pop(person.key, None)
                rooms.pop(person.key, None)
                continue
            others = {r for k, r in rooms.items() if k != person.key and r}
            readings = [self.rules.reading(d, get) for d in person.devices]
            # Someone who has just come in through the front door is in its room until Bluetooth and
            # the presence sensors say otherwise.
            if status.by_door and status.got_home and (now - status.got_home).total_seconds() < t.at_door:
                readings.append(self.rules.door_reading(status.got_home))
                wakes.append(status.got_home + timedelta(seconds=t.at_door))
            steady = self.steadiness.get(person.key) or Steadiness(t.steady_hold)
            proposed = self.rules.place(readings, occupied, steady.current, others, long_unidentified)
            if proposed.room_id:
                rooms[person.key] = proposed.room_id
            else:
                rooms.pop(person.key, None)
            sensor = s.presence.get(proposed.room_id) if proposed.room_id else None
            first_since = get(sensor).last_changed if sensor and get(sensor) else None
            steady.update(proposed, now, first_since)
            self.steadiness[person.key] = steady
            best = self.rules.best_device(readings, occupied)
            if best is not None:
                sources[person.key] = "door" if best.kind == "door" else "bluetooth"
            elif steady.current and steady.current.room_id:
                sources[person.key] = "presence"
        if any(st.is_pending for st in self.steadiness.values()):
            wakes.append(now + timedelta(seconds=t.steady_hold + 0.1))

        people = {}
        for person in s.people:
            status, changed = statuses[person.key]
            if not status.is_home:
                people[person.key] = PersonResult(False, status.left_at or changed, False, "away", None, None, None)
                continue
            steady = self.steadiness.get(person.key)
            place = steady.current if steady and steady.current else HOME
            people[person.key] = PersonResult(
                True, status.got_home, status.by_door, place.room_id or "home", place.floor_id,
                steady.since if steady else None, sources.get(person.key))
        placed = {p.place for p in people.values() if p.is_home}
        others_rooms = [r for f in self.rules.layout.floors for r in (x["id"] for x in f["rooms"])
                        if r in occupied and r not in placed]
        guest_ends = [since + timedelta(seconds=t.guest_max) for since in self.guests.values()]
        wakes += guest_ends
        result = Result(people, others_rooms, dict(self.guests))
        self.last = result
        future = [w for w in wakes if w > now]
        return result, (min(future) if future else None)
