"""Push in a real (test) Home Assistant: setup, the actions, storage, and Apple's answers (Apple
itself is played by a stand-in: nothing leaves the machine).

Needs pytest-homeassistant-custom-component; the module's own tests (test_push.py) don't:
    uv run --no-project --python 3.14 --with pytest-homeassistant-custom-component --with pyyaml pytest tests
"""
import json
import shutil
from pathlib import Path

import pytest

pytest.importorskip("pytest_homeassistant_custom_component")

import httpx  # noqa: E402
import jwt  # noqa: E402
from cryptography.hazmat.primitives import serialization  # noqa: E402
from cryptography.hazmat.primitives.asymmetric import ec  # noqa: E402
from homeassistant.core import Context  # noqa: E402
from homeassistant.exceptions import HomeAssistantError, ServiceValidationError  # noqa: E402
from homeassistant.setup import async_setup_component  # noqa: E402
from pytest_homeassistant_custom_component.common import MockUser  # noqa: E402

import custom_components.hearthside_push as hearthside_push  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
KEY_FILE = "AuthKey_XXXXXXXXXX.p8"  # the name the repo's hearthside_push.yaml gives; the key here is made up
TOKEN_A = "a1" * 32
TOKEN_B = "b2" * 32
TOKEN_C = "c3" * 32


@pytest.fixture(autouse=True)
def auto_enable_custom_integrations(enable_custom_integrations):
    yield


@pytest.fixture(autouse=True)
def no_waiting(monkeypatch):
    monkeypatch.setattr(hearthside_push, "RETRY_AFTER", 0)


class Apple:
    """Stands in for Apple: records what it was sent and answers as told."""

    def __init__(self):
        self.requests: list[httpx.Request] = []
        # Device token -> the answers to give, in order; the last one repeats. Default: 200.
        self.answers: dict[str, list] = {}

    def handle(self, request: httpx.Request) -> httpx.Response:
        self.requests.append(request)
        token = request.url.path.rsplit("/", 1)[-1]
        answers = self.answers.get(token, [200])
        answer = answers.pop(0) if len(answers) > 1 else answers[0]
        if isinstance(answer, Exception):
            raise answer
        status, reason = answer if isinstance(answer, tuple) else (answer, None)
        return httpx.Response(status, json={"reason": reason} if reason else None)

    def sent_to(self):
        return [r.url.path.rsplit("/", 1)[-1] for r in self.requests]


@pytest.fixture
def apple(monkeypatch):
    apple = Apple()
    monkeypatch.setattr(hearthside_push, "_make_client",
                        lambda hass: httpx.AsyncClient(transport=httpx.MockTransport(apple.handle)))
    return apple


@pytest.fixture(autouse=True)
def clean_config(hass):
    """The test Home Assistant's config folder is shared by every test: leave no settings or key in it."""
    config = Path(hass.config.config_dir)

    def clean():
        for name in ("hearthside_push.yaml", KEY_FILE):
            (config / name).unlink(missing_ok=True)

    clean()
    yield
    clean()


@pytest.fixture
def public_key(hass, clean_config):
    """Puts the repo's settings and a made-up push key in the config folder. Returns the public half."""
    private = ec.generate_private_key(ec.SECP256R1())
    config = Path(hass.config.config_dir)
    shutil.copy(ROOT / "hearthside_push.yaml", config / "hearthside_push.yaml")
    (config / KEY_FILE).write_bytes(private.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    return private.public_key()


async def setup(hass):
    assert await async_setup_component(hass, "hearthside_push", {"hearthside_push": {}})
    await hass.async_block_till_done()


async def user_for(hass, person: str) -> Context:
    """A Home Assistant user linked to a person entity, as a call's context."""
    user = MockUser(name=person).add_to_hass(hass)
    hass.states.async_set(person, "home", {"user_id": user.id})
    return Context(user_id=user.id)


async def call(hass, action, data, context=None, response=True):
    return await hass.services.async_call("hearthside_push", action, data, blocking=True, context=context,
                                          return_response=response)


async def register_three(hass):
    robin = await user_for(hass, "person.robin_hale")
    morgan = await user_for(hass, "person.morgan")
    await call(hass, "register", {"token": TOKEN_A, "name": "Robin's iPhone"}, robin)
    await call(hass, "register", {"token": TOKEN_B, "environment": "sandbox", "name": "Robin's iPad", "muted": ["pets"]}, robin)
    await call(hass, "register", {"token": TOKEN_C, "name": "Morgan's iPhone"}, morgan)


# MARK: registering

async def test_a_phone_belongs_to_the_person_whose_user_registered_it(hass, hass_storage, public_key, apple):
    await setup(hass)
    morgan = await user_for(hass, "person.morgan")
    answer = await call(hass, "register", {"token": TOKEN_A.upper(), "name": "Morgan's iPhone", "muted": ["pets"]}, morgan)
    assert answer == {"person": "morgan", "environment": "production", "muted": ["pets"]}
    stored = hass_storage["hearthside_push"]["data"]["devices"]
    assert [(d["token"], d["person"], d["environment"], d["name"], d["muted"]) for d in stored] == [
        (TOKEN_A, "morgan", "production", "Morgan's iPhone", ["pets"])]
    assert stored[0]["updated"]


async def test_a_phone_can_say_whose_it_is(hass, public_key, apple):
    await setup(hass)
    assert (await call(hass, "register", {"token": TOKEN_A, "person": "robin"}))["person"] == "robin"
    # Naming a person wins over the user who called.
    morgan = await user_for(hass, "person.morgan")
    assert (await call(hass, "register", {"token": TOKEN_A, "person": "robin"}, morgan))["person"] == "robin"


async def test_registering_is_refused_for_nobody_or_a_stranger_or_a_bad_token(hass, hass_storage, public_key, apple):
    await setup(hass)
    stranger = Context(user_id=MockUser(name="Sitter").add_to_hass(hass).id)
    with pytest.raises(ServiceValidationError, match="say whose phone"):
        await call(hass, "register", {"token": TOKEN_A}, stranger)
    with pytest.raises(ServiceValidationError, match="say whose phone"):
        await call(hass, "register", {"token": TOKEN_A})
    with pytest.raises(ServiceValidationError, match="sitter is not one of the people"):
        await call(hass, "register", {"token": TOKEN_A, "person": "sitter"})
    with pytest.raises(ServiceValidationError, match="not a device token"):
        await call(hass, "register", {"token": "hello", "person": "robin"})
    assert "hearthside_push" not in hass_storage


async def test_the_phones_are_remembered_over_a_restart(hass, hass_storage, public_key, apple):
    hass_storage["hearthside_push"] = {"version": 1, "key": "hearthside_push", "data": {"devices": [
        {"token": TOKEN_A, "environment": "production", "person": "robin", "name": "Robin's iPhone", "muted": [], "updated": ""}]}}
    await setup(hass)
    assert await call(hass, "send", {"title": "Hello"}) == {"sent": 1, "failed": 0, "removed": 0}
    assert apple.sent_to() == [TOKEN_A]


async def test_unregistering_forgets_the_phone(hass, hass_storage, public_key, apple):
    await setup(hass)
    await register_three(hass)
    await call(hass, "unregister", {"token": TOKEN_A}, response=False)
    await call(hass, "unregister", {"token": "not a token"}, response=False)
    assert [d["token"] for d in hass_storage["hearthside_push"]["data"]["devices"]] == [TOKEN_B, TOKEN_C]


# MARK: sending

async def test_a_notification_reaches_apple_signed_and_addressed(hass, public_key, apple):
    await setup(hass)
    await register_three(hass)
    answer = await call(hass, "send", {
        "to": "robin", "title": "Front door", "message": "Someone is at the door", "kind": "doorbell",
        "link": "camera", "urgency": "time-sensitive", "image": "camera.front_doorbell",
        "collapse": "doorbell", "expires": 120})
    assert answer == {"sent": 2, "failed": 0, "removed": 0}

    by_token = {r.url.path.rsplit("/", 1)[-1]: r for r in apple.requests}
    assert set(by_token) == {TOKEN_A, TOKEN_B}
    # Each phone's token goes to the Apple host it is good for.
    assert str(by_token[TOKEN_A].url) == f"https://api.push.apple.com/3/device/{TOKEN_A}"
    assert str(by_token[TOKEN_B].url) == f"https://api.sandbox.push.apple.com/3/device/{TOKEN_B}"

    request = by_token[TOKEN_A]
    assert request.method == "POST"
    assert request.headers["apns-topic"] == "com.example.hearthside"
    assert request.headers["apns-push-type"] == "alert"
    assert request.headers["apns-priority"] == "10"
    assert request.headers["apns-collapse-id"] == "doorbell"
    assert int(request.headers["apns-expiration"]) > 0
    scheme, bearer = request.headers["authorization"].split(" ")
    assert scheme == "bearer"
    assert jwt.get_unverified_header(bearer)["kid"] == "XXXXXXXXXX"
    assert jwt.decode(bearer, public_key, algorithms=["ES256"])["iss"] == "TEAM123456"
    assert json.loads(request.content) == {
        "aps": {"alert": {"title": "Front door", "body": "Someone is at the door"},
                "interruption-level": "time-sensitive", "sound": "default", "category": "doorbell",
                "thread-id": "doorbell", "mutable-content": 1},
        "kind": "doorbell", "link": "camera", "image": "camera.front_doorbell",
    }


async def test_everyone_is_told_unless_people_are_named_and_a_muted_kind_is_skipped(hass, public_key, apple):
    await setup(hass)
    await register_three(hass)
    await call(hass, "send", {"title": "Hello"}, response=False)
    assert sorted(apple.sent_to()) == [TOKEN_A, TOKEN_B, TOKEN_C]
    apple.requests.clear()
    assert await call(hass, "send", {"title": "Food is low", "kind": "pets"}) == {"sent": 2, "failed": 0, "removed": 0}
    assert sorted(apple.sent_to()) == [TOKEN_A, TOKEN_C]
    apple.requests.clear()
    assert await call(hass, "send", {"to": ["morgan"], "title": "Hello"}) == {"sent": 1, "failed": 0, "removed": 0}
    assert apple.sent_to() == [TOKEN_C]


async def test_sending_with_no_phones_sends_nothing(hass, public_key, apple):
    await setup(hass)
    assert await call(hass, "send", {"title": "Hello"}) == {"sent": 0, "failed": 0, "removed": 0}
    assert apple.requests == []


async def test_a_send_that_makes_no_sense_is_refused(hass, public_key, apple):
    await setup(hass)
    await register_three(hass)
    with pytest.raises(ServiceValidationError, match="sitter is not one of the people"):
        await call(hass, "send", {"to": ["robin", "sitter"], "title": "Hello"})
    with pytest.raises(ServiceValidationError, match="4096"):
        await call(hass, "send", {"title": "Hello", "message": "x" * 5000})
    with pytest.raises(ServiceValidationError, match="needs a title"):
        await call(hass, "send", {"title": " "})
    assert apple.requests == []


async def test_a_phone_apple_no_longer_knows_is_forgotten(hass, hass_storage, public_key, apple):
    await setup(hass)
    await register_three(hass)
    apple.answers = {TOKEN_A: [(410, "Unregistered")], TOKEN_B: [(400, "BadDeviceToken")]}
    assert await call(hass, "send", {"title": "Hello"}) == {"sent": 1, "failed": 0, "removed": 2}
    assert [d["token"] for d in hass_storage["hearthside_push"]["data"]["devices"]] == [TOKEN_C]
    # No second try for a phone that is gone.
    assert sorted(apple.sent_to()) == [TOKEN_A, TOKEN_B, TOKEN_C]


async def test_one_more_try_when_apple_is_unwell_or_out_of_reach(hass, hass_storage, public_key, apple):
    await setup(hass)
    await register_three(hass)
    apple.answers = {
        TOKEN_A: [(503, "ServiceUnavailable"), 200],            # better on the second try
        TOKEN_B: [httpx.ConnectError("no route"), 200],         # so is the network
        TOKEN_C: [(500, "InternalServerError")],                # still unwell
    }
    assert await call(hass, "send", {"title": "Hello"}) == {"sent": 2, "failed": 1, "removed": 0}
    assert sorted(apple.sent_to()) == [TOKEN_A, TOKEN_A, TOKEN_B, TOKEN_B, TOKEN_C, TOKEN_C]
    # A phone that could not be reached is kept.
    assert len(hass_storage["hearthside_push"]["data"]["devices"]) == 3


async def test_an_expired_signing_token_is_signed_again(hass, public_key, apple):
    await setup(hass)
    await call(hass, "register", {"token": TOKEN_A, "person": "robin"})
    apple.answers = {TOKEN_A: [(403, "ExpiredProviderToken"), 200]}
    assert await call(hass, "send", {"title": "Hello"}) == {"sent": 1, "failed": 0, "removed": 0}
    first, second = (r.headers["authorization"] for r in apple.requests)
    assert first != second
    assert jwt.decode(second.split(" ")[1], public_key, algorithms=["ES256"])["iss"] == "TEAM123456"


async def test_a_wrong_key_fails_without_trying_again(hass, hass_storage, public_key, apple):
    await setup(hass)
    await call(hass, "register", {"token": TOKEN_A, "person": "robin"})
    apple.answers = {TOKEN_A: [(403, "InvalidProviderToken")]}
    assert await call(hass, "send", {"title": "Hello"}) == {"sent": 0, "failed": 1, "removed": 0}
    assert apple.sent_to() == [TOKEN_A]
    assert len(hass_storage["hearthside_push"]["data"]["devices"]) == 1


# MARK: settings

async def test_without_its_settings_home_assistant_still_starts_and_the_actions_say_why(hass, apple):
    await setup(hass)
    with pytest.raises(HomeAssistantError, match="hearthside_push.yaml could not be read"):
        await call(hass, "send", {"title": "Hello"})
    with pytest.raises(HomeAssistantError, match="not set up"):
        await call(hass, "register", {"token": TOKEN_A, "person": "robin"})
    with pytest.raises(HomeAssistantError, match="not set up"):
        await call(hass, "reload", {}, response=False)


async def test_reload_picks_up_the_settings_and_the_key(hass, apple, request):
    await setup(hass)
    request.getfixturevalue("public_key")  # the files arrive after Home Assistant started
    await call(hass, "reload", {}, response=False)
    await call(hass, "register", {"token": TOKEN_A, "person": "robin"})
    assert await call(hass, "send", {"title": "Hello"}) == {"sent": 1, "failed": 0, "removed": 0}


async def test_a_missing_or_broken_key_says_so(hass, public_key, apple):
    config = Path(hass.config.config_dir)
    (config / KEY_FILE).write_text("not a key")
    await setup(hass)
    with pytest.raises(HomeAssistantError, match="could not sign"):
        await call(hass, "send", {"title": "Hello"})
    (config / KEY_FILE).unlink()
    with pytest.raises(HomeAssistantError, match=f"{KEY_FILE} could not be read"):
        await call(hass, "reload", {}, response=False)


async def test_a_bad_edit_keeps_the_last_good_settings(hass, public_key, apple):
    await setup(hass)
    await call(hass, "register", {"token": TOKEN_A, "person": "robin"})
    (Path(hass.config.config_dir) / "hearthside_push.yaml").write_text("people: [oops")
    with pytest.raises(HomeAssistantError):
        await call(hass, "reload", {}, response=False)
    assert await call(hass, "send", {"title": "Hello"}) == {"sent": 1, "failed": 0, "removed": 0}
