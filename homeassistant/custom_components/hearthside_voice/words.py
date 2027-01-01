"""The voice integration's settings and its words, with no Home Assistant imports, so they can be read
and tested on their own.

Three files feed it:
- /config/hearthside_voice.yaml: what voice needs that nothing else says (the blinds and the speakers
  in each room, the routines it may run and their spoken names, the front door, the alarm, the pets). Master copy:
  homeassistant/hearthside_voice.yaml.
- /config/hearthside_presence.yaml: the people (their key, name and person entity). Read, never copied,
  so a person is added in one place.
- custom_components/hearthside_presence/layout.json: the app's rooms, with their names and aliases.

Room ids are the app's ("office", "primary_bedroom"), never Home Assistant's area ids.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field

# Voice may never touch these, except the two things named in the settings (the front door lock, to
# lock it, and the alarm panel, to arm it). A routine that refers to either is not run by voice.
GUARDED_DOMAINS = ("lock", "alarm_control_panel")
ROUTINE_DOMAINS = ("scene", "script")
# Words that mean "the room I am in" and "every room".
HERE = {"here", "in here", "this room", "this", "my room", "the room"}
EVERYWHERE = {"all", "all the", "every", "everywhere", "all of the", "the whole house", "whole house"}
EVERYONE = {"everyone", "everybody", "every one", "all of us"}


class SettingsError(ValueError):
    """The settings say something voice can't follow."""


def normalize(text: str) -> str:
    """Lower case, apostrophes and punctuation gone, spaces single: "Robin's Room" -> "robins room"."""
    s = (text or "").lower().replace("\u2019", "'").replace("'", "")
    s = re.sub(r"[^a-z0-9%]+", " ", s)
    return " ".join(s.split())


def strip_article(text: str) -> str:
    """What is left of a spoken name without "the" or "my" in front of it."""
    for prefix in ("the ", "my ", "our "):
        if text.startswith(prefix):
            return text[len(prefix):]
    return text


def spoken_list(items: list[str]) -> str:
    """"Back door", "Back door and roof hatch", "Back door, roof hatch and bistro window"."""
    if not items:
        return ""
    later = [item[:1].lower() + item[1:] for item in items[1:]]
    if not later:
        return items[0]
    return ", ".join([items[0], *later[:-1]]) + " and " + later[-1]


def is_are(items: list) -> str:
    return "is" if len(items) == 1 else "are"


def _entity(value, domains: tuple[str, ...], where: str) -> str:
    if not isinstance(value, str) or "." not in value:
        raise SettingsError(f"{where}: {value!r} is not an entity id")
    if value.split(".", 1)[0] not in domains:
        raise SettingsError(f"{where}: {value} is not a {' or '.join(domains)} entity")
    return value


@dataclass(frozen=True)
class Room:
    id: str
    name: str
    floor: str


@dataclass(frozen=True)
class Person:
    key: str
    name: str
    person: str  # the person entity, whose user_id attribute links it to a Home Assistant user


@dataclass(frozen=True)
class Routine:
    name: str
    entity: str
    aliases: tuple[str, ...] = ()

    def spoken(self) -> list[str]:
        return [normalize(self.name), *(normalize(a) for a in self.aliases)]


@dataclass
class Settings:
    blinds: dict[str, list[str]]           # room id -> cover entity ids, in the order the app shows them
    routines: list[Routine]
    lock: str
    door_contact: str
    door_zone: str | None                  # the alarm's own zone on the front door: the same door
    panel: str
    auto_bypass: str
    arming_switches: dict[str, bool]       # switch -> on/off, set before every arm, as the app does
    snack: str
    litter_drawer: str
    spoken_rooms: dict[str, str]           # extra words for rooms ("bedroom" -> primary_bedroom)
    weather: str = "weather.home"          # the forecast voice reads, the one the app's Home shows
    # room id -> its Sonos speakers, the one music starts on first (the others join it)
    speakers: dict[str, list[str]] = field(default_factory=dict)
    people: list[Person] = field(default_factory=list)
    rooms: dict[str, Room] = field(default_factory=dict)
    # normalized spoken name -> room id; None where a name is two rooms' ("hall")
    _room_names: dict[str, str | None] = field(default_factory=dict)

    @classmethod
    def from_files(cls, voice: dict, presence: dict, layout: dict) -> "Settings":
        if not isinstance(voice, dict):
            raise SettingsError("hearthside_voice.yaml is empty or not a mapping")
        rooms = {}
        for floor in layout.get("floors", []):
            for room in floor.get("rooms", []):
                rooms[room["id"]] = Room(room["id"], room["name"], floor["id"])

        blinds = {}
        for room_id, covers in (voice.get("blinds") or {}).items():
            if room_id not in rooms:
                raise SettingsError(f"blinds: {room_id} is not one of the app's rooms (layout.json)")
            covers = covers if isinstance(covers, list) else [covers]
            blinds[room_id] = [_entity(c, ("cover",), f"blinds.{room_id}") for c in covers]

        routines = []
        for i, item in enumerate(voice.get("routines") or []):
            if not isinstance(item, dict) or not item.get("name"):
                raise SettingsError(f"routines[{i}] needs a name and an entity")
            routines.append(Routine(str(item["name"]),
                                    _entity(item.get("entity"), ROUTINE_DOMAINS, f"routines.{item['name']}"),
                                    tuple(str(a) for a in item.get("aliases") or ())))

        speakers = {}
        for room_id, players in (voice.get("speakers") or {}).items():
            if room_id not in rooms:
                raise SettingsError(f"speakers: {room_id} is not one of the app's rooms (layout.json)")
            players = players if isinstance(players, list) else [players]
            speakers[room_id] = [_entity(p, ("media_player",), f"speakers.{room_id}") for p in players]

        door = voice.get("front_door") or {}
        alarm = voice.get("alarm") or {}
        pets = voice.get("pets") or {}
        switches = {}
        for entity_id, on in (alarm.get("arming_switches") or {}).items():
            if not isinstance(on, bool):
                raise SettingsError(f"alarm.arming_switches.{entity_id} must be true or false")
            switches[_entity(entity_id, ("switch",), "alarm.arming_switches")] = on

        spoken_rooms = {}
        for words, room_id in (voice.get("spoken_rooms") or {}).items():
            if room_id not in rooms:
                raise SettingsError(f"spoken_rooms: {room_id} is not one of the app's rooms (layout.json)")
            spoken_rooms[normalize(str(words))] = room_id

        people = []
        for key, person in ((presence or {}).get("people") or {}).items():
            people.append(Person(key, str(person.get("name") or key.title()), str(person.get("person") or "")))

        settings = cls(
            blinds=blinds,
            routines=routines,
            lock=_entity(door.get("lock"), ("lock",), "front_door.lock"),
            door_contact=_entity(door.get("contact"), ("binary_sensor",), "front_door.contact"),
            door_zone=_entity(door["alarm_zone"], ("binary_sensor",), "front_door.alarm_zone")
            if door.get("alarm_zone") else None,
            panel=_entity(alarm.get("panel"), ("alarm_control_panel",), "alarm.panel"),
            auto_bypass=_entity(alarm.get("auto_bypass"), ("binary_sensor",), "alarm.auto_bypass"),
            arming_switches=switches,
            snack=_entity(pets.get("snack"), ("button",), "pets.snack"),
            litter_drawer=_entity(pets.get("litter_drawer"), ("sensor",), "pets.litter_drawer"),
            spoken_rooms=spoken_rooms,
            weather=_entity(voice.get("weather") or "weather.home", ("weather",), "weather"),
            speakers=speakers,
            people=people,
            rooms=rooms,
        )
        settings._room_names = settings._make_room_names(layout)
        return settings

    def _make_room_names(self, layout: dict) -> dict[str, str | None]:
        names: dict[str, str | None] = {}
        for floor in layout.get("floors", []):
            for room in floor.get("rooms", []):
                for name in (room["name"], *room.get("aliases", [])):
                    key = normalize(name)
                    # A name two rooms share ("Hall", "Bath") is no room's.
                    names[key] = room["id"] if names.get(key, room["id"]) == room["id"] else None
                names[normalize(room["id"].replace("_", " "))] = room["id"]
        names.update(self.spoken_rooms)
        return names

    # ---- Rooms ----

    def room_name(self, room_id: str) -> str:
        room = self.rooms.get(room_id)
        return room.name if room else room_id.replace("_", " ").title()

    def resolve_room(self, text: str) -> str | None:
        """The room id a spoken name means, or None. "the spare room" -> guest_bedroom."""
        said = normalize(text)
        for candidate in (said, strip_article(said)):
            candidate = re.sub(r"\b(blinds?|shades?)\b", "", candidate).strip()
            for name in (candidate, strip_article(candidate)):
                if name in self._room_names:
                    return self._room_names[name]
        return None

    def rooms_with_blinds(self) -> list[str]:
        return [room_id for room_id, covers in self.blinds.items() if covers]

    def rooms_with_speakers(self) -> list[str]:
        return [room_id for room_id, players in self.speakers.items() if players]

    # ---- People ----

    def resolve_person(self, text: str) -> Person | None:
        said = strip_article(normalize(text))
        # "Morgan's" (in "where's Morgan's phone"?) is said "morgans" once the apostrophe is gone.
        candidates = [said, said[:-1]] if said.endswith("s") else [said]
        for candidate in candidates:
            for person in self.people:
                names = {normalize(person.key), normalize(person.name), normalize(person.name).split(" ")[0]}
                if candidate in names:
                    return person
        return None

    # ---- Routines ----

    def resolve_routine(self, text: str) -> Routine | None:
        said = strip_article(normalize(text))
        said = re.sub(r"\s+(scene|routine|mode)$", "", said)
        for routine in self.routines:
            if said in routine.spoken() or said == normalize(routine.entity.split(".", 1)[1].replace("_", " ")):
                return routine
        return None

    def spoken_routines(self) -> dict[str, str]:
        """Every way to say each routine, as the sentences' list has them: spoken words -> routine name."""
        return {words: routine.name for routine in self.routines for words in routine.spoken()}


def blinds_speech(verb: str, position: int, count: int, room_name: str | None) -> str:
    """"Closing the 2 Office blinds.", "Opening the Office blind.", "Setting all 7 blinds to 30%"."""
    if room_name is None:
        what = f"all {count} blinds" if count != 1 else "the only blind"
    elif count == 1:
        what = f"the {room_name} blind"
    else:
        what = f"the {count} {room_name} blinds"
    if verb == "Setting":
        return f"Setting {what} to {position}%."
    return f"{verb} {what}."


# ---- The weather ----

# Home Assistant's weather conditions in words, as the app's Home screen says them (WeatherSummary).
CONDITIONS = {
    "clear-night": "clear", "cloudy": "cloudy", "exceptional": "unusual weather", "fog": "fog", "hail": "hail",
    "lightning": "thunderstorms", "lightning-rainy": "thunderstorms", "partlycloudy": "partly cloudy",
    "pouring": "heavy rain", "rainy": "rain", "snowy": "snow", "snowy-rainy": "sleet", "sunny": "sunny",
    "windy": "windy", "windy-variant": "windy",
}
WEEKDAYS = ("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")
# Less than this much in a day is no rain: a trace, by the forecast's unit.
_DRY = {"in": 0.04, "mm": 1.0}
_UNIT_WORDS = {"in": ("inch", "inches"), "mm": ("millimeter", "millimeters")}


def condition_words(condition: str | None) -> str | None:
    return CONDITIONS.get(condition or "")


def degrees(value) -> str | None:
    return f"{round(float(value))}°" if isinstance(value, (int, float)) else None


def days_ahead(day: str | None, weekday_today: int) -> int:
    """How many days from today a spoken day is: "today" 0, "tomorrow" 1, "saturday" the next Saturday
    (today, if today is Saturday). weekday_today is Monday 0."""
    if day in (None, "today"):
        return 0
    if day == "tomorrow":
        return 1
    return (WEEKDAYS.index(day) - weekday_today) % 7


def _precipitation(entry: dict, unit: str | None, asked: str | None) -> str:
    """The sentence about rain or snow, or "" when there is none to tell. `asked` is "rain" or "snow"
    when the question was about it ("will it rain"), and then a dry day says so."""
    kind = asked or ("snow" if entry.get("condition") in ("snowy", "snowy-rainy") else "rain")
    chance = entry.get("precipitation_probability")
    amount = entry.get("precipitation")
    if isinstance(chance, (int, float)):
        if chance >= 20:
            return f" There's a {round(chance)}% chance of {kind}."
    elif isinstance(amount, (int, float)) and amount >= _DRY.get(unit or "", _DRY["mm"]):
        one, many = _UNIT_WORDS.get(unit or "", (unit or "", unit or ""))
        shown = f"{amount:g}" if unit == "in" else f"{round(amount)}"
        return f" About {shown} {one if shown == '1' else many} of {kind} is expected."
    if asked:
        return f" No {kind} is expected."
    return ""


def forecast_speech(label: str, entry: dict, unit: str | None, asked: str | None = None) -> str:
    """"Tomorrow: sunny, with a high of 50° and a low of 37°." and the rain, when there is any (or when
    asked about it)."""
    words = condition_words(entry.get("condition"))
    high, low = degrees(entry.get("temperature")), degrees(entry.get("templow"))
    temps = (f"a high of {high} and a low of {low}" if high and low else
             f"a high of {high}" if high else f"a low of {low}" if low else "")
    if words and temps:
        speech = f"{label}: {words}, with {temps}."
    elif words or temps:
        speech = f"{label}: {words or temps}."
    else:
        speech = f"{label}: no forecast."
    return speech + _precipitation(entry, unit, asked)


def now_speech(condition: str | None, temperature, today: dict | None, unit: str | None,
               asked: str | None = None) -> str:
    """"It's 39° and cloudy. Today's high is 41° and the low 38°." with the rain today, when there is
    any (or when asked about it)."""
    words, now = condition_words(condition), degrees(temperature)
    if now and words:
        speech = f"It's {now} and {words}." if words not in ("rain", "snow", "fog", "hail", "sleet", "heavy rain",
                                                            "thunderstorms", "unusual weather") \
            else f"It's {now}, with {words}."
    elif now or words:
        speech = f"It's {now or words}."
    else:
        speech = "I can't tell what the weather is."
    if today:
        high, low = degrees(today.get("temperature")), degrees(today.get("templow"))
        if high and low:
            speech += f" Today's high is {high} and the low {low}."
        elif high:
            speech += f" Today's high is {high}."
        speech += _precipitation(today, unit, asked)
    elif asked:
        speech += " I don't have today's forecast."
    return speech


def blinds_choice(position: int, room_name: str) -> dict:
    """One answer to "Which blinds?": what to show, and the sentence that picks it."""
    if position == 0:
        say = f"close the {room_name.lower()} blinds"
    elif position == 100:
        say = f"open the {room_name.lower()} blinds"
    else:
        say = f"set the {room_name.lower()} blinds to {position} percent"
    return {"label": room_name, "say": say}


# ---- Music ----
#
# "Play Ordinary in the living room": the words after "play" are searched on Spotify and the best
# match plays on the room's Sonos speakers. These read the words and Spotify's answer; the intent
# (HearthsidePlayMusic) does the asking and the playing.

# The kinds Spotify's search gives, as its answer names them.
SPOTIFY_KINDS = {"track": "tracks", "artist": "artists", "album": "albums", "playlist": "playlists"}
# Words that mean "go on with what was playing", not a search.
RESUME = {"music", "the music", "some music", "my music", "something", "the radio"}


@dataclass(frozen=True)
class MusicAsk:
    """What was asked for: the words to search, the kind if one was said, an artist if one was said
    ("Ordinary by Alex Warren"), and whether any match will do ("some jazz")."""

    words: str
    kind: str | None = None
    by: str | None = None
    loose: bool = False


@dataclass(frozen=True)
class MusicPick:
    """What will play: its Spotify kind and address (spotify:track:…), its name, and who made it."""

    kind: str
    uri: str
    name: str
    by: str | None = None


def read_music(text: str) -> MusicAsk:
    """"the album Thriller" -> album "thriller"; "Ordinary by Alex Warren" -> a song by an artist;
    "songs by Drake" -> the artist; "some jazz" -> anything for "jazz"."""
    said = normalize(text)
    said = re.sub(r"\s+(on|from) spotify$", "", said)
    loose = False
    for lead in ("me ", "us "):
        if said.startswith(lead):
            said = said[len(lead):]
    if said.startswith("some "):
        said, loose = said[5:], True
    # "relaxing jazz in the background" is a mood, not a title.
    background = re.sub(r"\s+(?:in|for) the background$|\s+as background music$", "", said)
    if background != said:
        said, loose = background, True
    # "a relaxing jazz playlist": the article is not part of the name.
    said = re.sub(r"^an? (?=.*\b(?:playlist|album|song|track)$)", "", said)
    patterns = (
        (r"^(?:songs|music|something|anything|stuff|tracks) (?:by|from) (.+)$", "artist"),
        (r"^(?:the )?artist (.+)$", "artist"),
        (r"^(?:the )?(?:song|track) (.+)$", "track"),
        (r"^(.+) (?:song|track)$", "track"),
        (r"^(?:the )?album (.+)$", "album"),
        (r"^(?:the )?(.+) album$", "album"),
        (r"^(?:the |my |our )?playlist (.+)$", "playlist"),
        (r"^(?:the |my |our )?(.+) playlist$", "playlist"),
    )
    for pattern, kind in patterns:
        if found := re.match(pattern, said):
            return MusicAsk(found.group(1).strip(), kind, loose=loose)
    if found := re.match(r"^(.+?) by (.+)$", said):
        return MusicAsk(found.group(1).strip(), "track", by=found.group(2).strip(), loose=loose)
    return MusicAsk(said, loose=loose)


def spotify_query(asked: MusicAsk) -> dict[str, str]:
    """Spotify's search parameters for what was asked."""
    if asked.by:
        return {"q": f"track:{asked.words} artist:{asked.by}", "type": "track"}
    return {"q": asked.words, "type": asked.kind or ",".join(SPOTIFY_KINDS)}


def _title(name: str) -> str:
    """A name as said: "Ordinary (Live)" and "Ordinary - Remastered 2011" are "ordinary"."""
    name = re.sub(r"\s*[\(\[].*?[\)\]]", "", name or "")
    name = re.sub(r"\s+-\s+.*$", "", name)
    return strip_article(normalize(name))


def _artists(item: dict) -> list[dict]:
    return [a for a in item.get("artists") or [] if isinstance(a, dict)]


def _by(item: dict) -> str | None:
    if item.get("type") == "playlist":
        return None
    names = [a.get("name") for a in _artists(item) if a.get("name")]
    return spoken_list(names) if names else None


def _pick(item: dict, kind: str) -> MusicPick | None:
    uri, name = item.get("uri"), item.get("name")
    if not isinstance(uri, str) or not uri.startswith("spotify:") or not name:
        return None
    return MusicPick(kind, uri, name, _by(item))


def pick_music(answer: dict, asked: MusicAsk) -> MusicPick | None:
    """The best match in Spotify's answer to a search, or None.

    A kind that was said wins. Otherwise a name said in full: an artist (when Spotify's songs for
    the words include theirs, so a little-known artist of the same name doesn't), then a song, an
    album, a playlist. Otherwise, for "some …", the first playlist; else the first song."""
    def items(kind: str) -> list[dict]:
        found = (answer.get(SPOTIFY_KINDS[kind]) or {}).get("items") or []
        return [item for item in found if isinstance(item, dict) and item.get("uri")]

    words = strip_article(normalize(asked.words))

    def first(kind: str, exact: bool = False) -> MusicPick | None:
        for item in items(kind):
            if not exact or _title(item.get("name", "")) == words:
                if pick := _pick(item, kind):
                    return pick
        return None

    if asked.by:
        # None when no song is theirs: "Stand by Me" is a song, not "Stand" by someone called Me.
        by = set(normalize(asked.by).split())
        for item in items("track"):
            if any(by <= set(normalize(a.get("name", "")).split()) for a in _artists(item)):
                return _pick(item, "track")
        return None
    if asked.kind:
        return first(asked.kind, exact=True) or first(asked.kind)
    for artist in items("artist"):
        if _title(artist.get("name", "")) == words and any(
                a.get("id") == artist.get("id") for track in items("track") for a in _artists(track)):
            return _pick(artist, "artist")
    for kind in ("track", "album", "playlist"):
        if pick := first(kind, exact=True):
            return pick
    if asked.loose:
        return first("playlist") or first("track")
    return first("track") or first("album") or first("playlist")


def artist_songs(answer: dict, artist_uri: str) -> list[MusicPick]:
    """An artist's songs from a search for them: Spotify no longer gives an artist's top songs."""
    artist_id = artist_uri.rsplit(":", 1)[-1]
    tracks = ((answer.get("tracks") or {}).get("items") or [])
    return [pick for track in tracks if isinstance(track, dict)
            and any(a.get("id") == artist_id for a in _artists(track))
            and (pick := _pick(track, "track")) is not None]


def split_room(words: str, settings: "Settings") -> tuple[str, str | None]:
    """The music and the room in "ordinary in the living room": the longest ending "in|on [the] <room>"
    that is a room, or "here" or "everywhere". Else the words, and no room."""
    said = (words or "").strip()
    parts = said.split()
    for i in range(1, len(parts) - 1):
        if parts[i].lower() not in ("in", "on"):
            continue
        room = " ".join(parts[i + 1:])
        spoken = normalize(room)
        if settings.resolve_room(room) or spoken in HERE or spoken in EVERYWHERE \
                or spoken in ("every room", "all rooms", "all the rooms"):
            return " ".join(parts[:i]), room
    return said, None


def music_speech(pick: MusicPick, where: str) -> str:
    """"Playing Ordinary by Alex Warren in the Living Room.", "Playing the album Thriller …"."""
    if pick.kind == "artist":
        what = f"songs by {pick.name}"
    elif pick.kind == "album":
        what = f"the album {pick.name}" + (f" by {pick.by}" if pick.by else "")
    elif pick.kind == "playlist":
        what = f"the playlist {pick.name}"
    else:
        what = pick.name + (f" by {pick.by}" if pick.by else "")
    return f"Playing {what} {where}."


def music_choice(asked_words: str, room_name: str) -> dict:
    """One answer to "Which room?"."""
    return {"label": room_name, "say": f"play {asked_words} in the {room_name.lower()}"}
