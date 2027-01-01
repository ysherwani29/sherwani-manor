"""Voice without Home Assistant: its words (rooms, people, routines), the settings against the app and
the sentences file, and the integration's own source read for the two things voice must never do.

    uvx --with pyyaml pytest tests/test_voice.py
"""
import ast
import json
import re
from pathlib import Path

import pytest
import yaml

ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parent
VOICE = ROOT / "custom_components" / "hearthside_voice"

import sys  # noqa: E402

sys.path.insert(0, str(VOICE))
import words  # noqa: E402  (the integration's words.py has no Home Assistant imports)


def load_settings():
    return words.Settings.from_files(
        yaml.safe_load((ROOT / "hearthside_voice.yaml").read_text()),
        yaml.safe_load((ROOT / "hearthside_presence.yaml").read_text()),
        json.loads((ROOT / "custom_components" / "hearthside_presence" / "layout.json").read_text()),
    )


@pytest.fixture(scope="module")
def settings():
    return load_settings()


# ---- Rules 1 and 2, read from the source ----

# Every (domain, service) the integration may call. Nothing else, and never unlock, open or disarm.
ALLOWED = {
    ("lock", "lock"),
    ("alarm_control_panel", "alarm_arm_home"), ("alarm_control_panel", "alarm_arm_away"),
    ("switch", "turn_on"), ("switch", "turn_off"),
    ("cover", "open_cover"), ("cover", "close_cover"), ("cover", "set_cover_position"),
    ("scene", "turn_on"), ("script", "turn_on"),
    ("button", "press"),
    ("weather", "get_forecasts"),
    ("media_player", "unjoin"), ("media_player", "join"), ("media_player", "play_media"),
    ("media_player", "media_play"),
    ("conversation", "reload"),
}


def sources():
    return sorted(VOICE.glob("*.py"))


def calls(tree):
    """Every service call in a module: hass.services.async_call(domain, service, ...) and the intents'
    own ask.call(domain, service, ...)."""
    for node in ast.walk(tree):
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute) and node.func.attr in (
                "async_call", "call", "call_service", "async_call_service"):
            yield node


def test_the_integration_only_calls_the_services_it_may():
    found = set()
    for path in sources():
        tree = ast.parse(path.read_text())
        for node in calls(tree):
            if node.func.attr == "async_call" and isinstance(node.func.value, ast.Attribute) \
                    and node.func.value.attr == "services" and node.args \
                    and not isinstance(node.args[0], ast.Constant):
                continue  # Ask.call's own body, which passes its arguments on
            if node.func.attr == "call" and len(node.args) < 2:
                continue
            domain, service = node.args[0], node.args[1]
            # Every call names its domain and service as plain words, so this test sees them all.
            assert isinstance(domain, ast.Constant) and isinstance(service, ast.Constant), \
                f"{path.name}:{node.lineno}: a service call must name its domain and service literally"
            found.add((domain.value, service.value))
    assert found and found <= ALLOWED, found - ALLOWED
    assert ("lock", "lock") in found and ("alarm_control_panel", "alarm_arm_home") in found


def strings_and_names(path):
    """Every string in a module's code (its docstrings left out: they may say what voice never does),
    and every name it uses."""
    tree = ast.parse(path.read_text())
    docs = set()
    for node in ast.walk(tree):
        if isinstance(node, (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)) and node.body \
                and isinstance(node.body[0], ast.Expr) and isinstance(node.body[0].value, ast.Constant):
            docs.add(id(node.body[0].value))
    strings = {n.value for n in ast.walk(tree) if isinstance(n, ast.Constant) and isinstance(n.value, str)
               and id(n) not in docs}
    names = {n.id for n in ast.walk(tree) if isinstance(n, ast.Name)} | {
        n.attr for n in ast.walk(tree) if isinstance(n, ast.Attribute)} | {
        alias.name for n in ast.walk(tree) if isinstance(n, ast.ImportFrom) for alias in n.names}
    return strings, names


def test_nothing_unlocks_the_door_or_turns_the_alarm_off():
    for path in sources():
        strings, names = strings_and_names(path)
        # Neither service's name is ever written, as words or as Home Assistant's constants.
        assert not strings & {"unlock", "alarm_disarm", "lock.unlock", "lock.open", "alarm_control_panel.alarm_disarm",
                              "disarm", "async_unlock", "async_open", "async_alarm_disarm"}, path.name
        assert not names & {"SERVICE_UNLOCK", "SERVICE_OPEN", "SERVICE_ALARM_DISARM", "async_unlock", "async_open",
                            "async_alarm_disarm"}, path.name
    # Nor does the sentences file send anything to Home Assistant's own intents.
    text = (ROOT / "custom_sentences" / "en" / "hearthside_voice.yaml").read_text()
    assert not re.search(r"^  Hass\w+:", text, re.M)


def test_no_settings_name_a_routine_that_is_a_lock_or_the_alarm(settings):
    for routine in settings.routines:
        assert routine.entity.split(".")[0] in ("scene", "script")
    with pytest.raises(words.SettingsError):
        words.Settings.from_files({"routines": [{"name": "Open up", "entity": "lock.front_door"}]}, {},
                                  {"floors": []})


# ---- The settings against the app and the sentences ----


def test_the_blinds_are_the_apps(settings):
    config = (REPO / "app/Hearthside/Model/HouseConfig.swift").read_text()
    app = {}
    for cover, room in re.findall(r'\.matter\("(\w+)", room: "(\w+)"', config):
        app.setdefault(room, []).append(f"cover.{cover}")
    assert settings.blinds == app


def test_the_routines_are_the_apps(settings):
    config = (REPO / "app/Hearthside/Model/HouseConfig.swift").read_text()
    scenes = dict(re.findall(r'HomeScene\(id: "((?:scene|script)\.\w+)", name: "([^"]+)"', config))
    for routine in settings.routines:
        if routine.entity in scenes:
            assert scenes[routine.entity] == routine.name


def test_the_sentences_list_every_routine_and_nothing_else(settings):
    sentences = yaml.safe_load((ROOT / "custom_sentences" / "en" / "hearthside_voice.yaml").read_text())
    listed = {words.normalize(v["in"]): v["out"] for v in sentences["lists"]["hearthside_routine"]["values"]}
    assert listed == settings.spoken_routines()


def test_the_sentences_name_only_their_own_intents():
    sentences = yaml.safe_load((ROOT / "custom_sentences" / "en" / "hearthside_voice.yaml").read_text())
    names = set(sentences["intents"])
    code = (VOICE / "intents.py").read_text()
    registered = set(re.findall(r'intent_type = "(Hearthside\w+)"', code))
    assert names == registered
    assert all(name.startswith("Hearthside") for name in names)


def test_the_people_come_from_presence(settings):
    assert [(p.key, p.name, p.person) for p in settings.people] == [
        ("robin", "Robin", "person.robin_hale"), ("morgan", "Morgan", "person.morgan")]


# ---- Words ----


@pytest.mark.parametrize(("said", "room"), [
    ("office", "office"),
    ("the office", "office"),
    ("Study", "office"),
    ("primary bedroom", "primary_bedroom"),
    ("bedroom", "primary_bedroom"),
    ("master bedroom", "primary_bedroom"),
    ("the Master Bedroom", "primary_bedroom"),
    ("spare room", "guest_bedroom"),
    ("the spare room", "guest_bedroom"),
    ("Guest Bedroom", "guest_bedroom"),
    ("kitchen", "kitchen"),
    ("Third Floor Landing", "hall_3"),
    ("hall", None),           # two rooms are called that
    ("garage", None),
])
def test_rooms_by_what_people_call_them(settings, said, room):
    assert settings.resolve_room(said) == room


def test_people_and_routines_by_name(settings):
    assert settings.resolve_person("Morgan").key == "morgan"
    assert settings.resolve_person("morgan's").key == "morgan"
    assert settings.resolve_person("robin").key == "robin"
    assert settings.resolve_person("Bob") is None
    assert settings.resolve_routine("TV down").entity == "script.living_room_tv_down"
    assert settings.resolve_routine("the good night scene").entity == "scene.good_night"
    assert settings.resolve_routine("goodnight").entity == "scene.good_night"
    assert settings.resolve_routine("bedtime") is None


def test_the_words_of_a_reply():
    assert words.spoken_list(["Back door"]) == "Back door"
    assert words.spoken_list(["Front door", "Back door", "Roof hatch"]) == "Front door, back door and roof hatch"
    assert words.blinds_speech("Closing", 0, 2, "Office") == "Closing the 2 Office blinds."
    assert words.blinds_speech("Opening", 100, 1, "Office") == "Opening the Office blind."
    assert words.blinds_speech("Setting", 30, 7, None) == "Setting all 7 blinds to 30%."
    assert words.blinds_choice(0, "Guest Bedroom") == {"label": "Guest Bedroom", "say": "close the guest bedroom blinds"}
    assert words.blinds_choice(40, "Office") == {"label": "Office", "say": "set the office blinds to 40 percent"}


# ---- The weather's words ----


def test_days_ahead():
    monday, saturday = 0, 5
    assert words.days_ahead(None, monday) == 0
    assert words.days_ahead("today", monday) == 0
    assert words.days_ahead("tomorrow", monday) == 1
    assert words.days_ahead("wednesday", monday) == 2
    assert words.days_ahead("saturday", saturday) == 0
    assert words.days_ahead("monday", saturday) == 2


def test_the_words_of_a_forecast():
    sunny = {"condition": "sunny", "temperature": 49.6, "templow": 37.2, "precipitation": 0}
    assert words.forecast_speech("Tomorrow", sunny, "in") == "Tomorrow: sunny, with a high of 50° and a low of 37°."
    assert words.forecast_speech("Tomorrow", sunny, "in", asked="snow").endswith(" No snow is expected.")
    snow = {"condition": "snowy", "temperature": 30, "templow": 22, "precipitation": 1}
    assert words.forecast_speech("Friday", snow, "in") == \
        "Friday: snow, with a high of 30° and a low of 22°. About 1 inch of snow is expected."
    rain_mm = {"condition": "rainy", "temperature": 12, "templow": 8, "precipitation": 6.4}
    assert words.forecast_speech("Sunday", rain_mm, "mm").endswith(" About 6 millimeters of rain is expected.")
    # A forecast with a chance of rain says the chance, not the amount.
    chance = {"condition": "cloudy", "temperature": 50, "templow": 40, "precipitation_probability": 60}
    assert words.forecast_speech("Tomorrow", chance, "in").endswith(" There's a 60% chance of rain.")


def test_the_words_of_the_weather_now():
    today = {"temperature": 41, "templow": 38, "precipitation": 0.3}
    assert words.now_speech("cloudy", 39, today, "in") == \
        "It's 39° and cloudy. Today's high is 41° and the low 38°. About 0.3 inches of rain is expected."
    assert words.now_speech("rainy", 39, None, "in") == "It's 39°, with rain."
    assert words.now_speech(None, None, None, "in", asked="rain") == \
        "I can't tell what the weather is. I don't have today's forecast."


# ---- Music ----


def test_the_speakers_are_the_apps(settings):
    app = (REPO / "app" / "Hearthside" / "Model" / "HouseConfig.swift").read_text()
    for room, players in settings.speakers.items():
        for player in players:
            assert f'("{room}", RoomDevice(entityId: "{player}", kind: .speaker' in app, (room, player)


@pytest.mark.parametrize("said, asked", [
    ("Ordinary", words.MusicAsk("ordinary")),
    ("ordinary by Alex Warren", words.MusicAsk("ordinary", "track", by="alex warren")),
    ("songs by Drake", words.MusicAsk("drake", "artist")),
    ("the album Thriller", words.MusicAsk("thriller", "album")),
    ("Thriller album", words.MusicAsk("thriller", "album")),
    ("my workout playlist", words.MusicAsk("workout", "playlist")),
    ("the song Believer", words.MusicAsk("believer", "track")),
    ("some jazz", words.MusicAsk("jazz", loose=True)),
    ("me some Taylor Swift on Spotify", words.MusicAsk("taylor swift", loose=True)),
])
def test_what_music_was_asked_for(said, asked):
    assert words.read_music(said) == asked


def spotify_answer(**kinds):
    """Spotify's search answer, with each kind's items as (name, id, [artist ids and names])."""
    def item(kind, name, ident, artists=()):
        found = {"type": kind, "name": name, "id": ident, "uri": f"spotify:{kind}:{ident}"}
        if kind in ("track", "album"):
            found["artists"] = [{"id": a, "name": n} for a, n in artists]
        return found
    return {f"{kind}s": {"items": [item(kind, *entry) for entry in entries]} for kind, entries in kinds.items()}


WARREN = ("warren", "Alex Warren")
ANSWER = spotify_answer(
    track=[("Ordinary", "ord", [WARREN]), ("Ordinary People", "people", [("legend", "John Legend")])],
    artist=[("Ordinary Boys", "boys")],
    album=[("Ordinary (Live)", "live", [WARREN])],
    playlist=[("Ordinary Days", "days")],
)


def test_a_song_named_in_full_is_played():
    pick = words.pick_music(ANSWER, words.read_music("ordinary"))
    assert pick == words.MusicPick("track", "spotify:track:ord", "Ordinary", "Alex Warren")
    assert words.music_speech(pick, "in the Living Room") == "Playing Ordinary by Alex Warren in the Living Room."


def test_an_artist_named_in_full_is_played_when_their_songs_come_up():
    answer = spotify_answer(track=[("Hotline Bling", "bling", [("drake", "Drake")])], artist=[("Drake", "drake")])
    pick = words.pick_music(answer, words.read_music("Drake"))
    assert (pick.kind, pick.name) == ("artist", "Drake")
    assert words.music_speech(pick, "everywhere") == "Playing songs by Drake everywhere."
    # A little-known artist with the song's name is passed over for the song.
    answer = spotify_answer(track=[("Believer", "bel", [("id", "Imagine Dragons")])], artist=[("Believer", "nobody")])
    assert words.pick_music(answer, words.read_music("believer")).kind == "track"


def test_a_kind_said_wins_and_some_takes_a_playlist():
    assert words.pick_music(ANSWER, words.read_music("the album ordinary")).uri == "spotify:album:live"
    loose = spotify_answer(track=[("Take Five", "five", [])], playlist=[("Jazz Classics", "jc")])
    pick = words.pick_music(loose, words.read_music("some jazz"))
    assert pick.uri == "spotify:playlist:jc"
    assert words.music_speech(pick, "in the Kitchen") == "Playing the playlist Jazz Classics in the Kitchen."


def test_a_song_by_someone_is_theirs_or_nothing():
    asked = words.read_music("ordinary people by john legend")
    assert words.pick_music(ANSWER, asked).uri == "spotify:track:people"
    assert words.pick_music(ANSWER, words.read_music("ordinary by someone else")) is None


def test_an_artists_songs():
    answer = spotify_answer(track=[("Hotline Bling", "bling", [("drake", "Drake")]),
                                   ("Not His", "other", [("x", "Someone")])])
    assert [p.uri for p in words.artist_songs(answer, "spotify:artist:drake")] == ["spotify:track:bling"]


def test_read_music_moods_and_articles():
    assert words.read_music("relaxing jazz in the background") == words.MusicAsk("relaxing jazz", loose=True)
    assert words.read_music("a relaxing jazz playlist") == words.MusicAsk("relaxing jazz", "playlist")
    assert words.read_music("a-ha").words == "a ha"   # a name, not an article
