"""Push without Home Assistant: the settings, the phones, the payload, the signing token and what
Apple's answers mean.

    uvx --with pyyaml --with pyjwt --with cryptography pytest tests
"""
import json

import jwt
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

import apns
from apns import Notification, ProviderToken, PushError, Registry, Settings, clean_token, outcome, reason_of

TOKEN_A = "a1" * 32
TOKEN_B = "b2" * 32
TOKEN_C = "c3" * 32


@pytest.fixture(scope="module")
def key():
    """A push key like Apple's: a P-256 private key in a PEM file. Returns (pem, public key)."""
    private = ec.generate_private_key(ec.SECP256R1())
    pem = private.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                serialization.NoEncryption()).decode()
    return pem, private.public_key()


# MARK: settings

GOOD = {"key_file": "AuthKey.p8", "key_id": "KEY1234567", "team_id": "TEAM123456",
        "topic": "com.example.app", "people": {"robin": "person.robin"}}


def test_settings_load():
    settings = Settings.from_dict(GOOD)
    assert settings.topic == "com.example.app"
    assert settings.people == {"robin": "person.robin"}


@pytest.mark.parametrize("change, says", [
    ({"key_id": ""}, "no key_id"),
    ({"topic": None}, "no topic"),
    ({"people": {}}, "no people"),
    ({"people": {"robin": "robin"}}, "person entity"),
])
def test_settings_say_what_is_missing(change, says):
    with pytest.raises(PushError, match=says):
        Settings.from_dict({**GOOD, **change})


def test_an_empty_settings_file_is_refused():
    with pytest.raises(PushError, match="empty"):
        Settings.from_dict(None)


# MARK: device tokens

def test_a_token_is_cleaned_to_lower_case_hex():
    assert clean_token("<A1A1 a1a1" + "a1" * 28 + ">") == TOKEN_A


@pytest.mark.parametrize("raw", ["", "hello", "a1" * 31, "zz" * 32, None])
def test_what_is_not_a_token_is_refused(raw):
    with pytest.raises(PushError):
        clean_token(raw)


# MARK: the phones

def phones():
    registry = Registry()
    registry.register(TOKEN_A, "production", "robin", "Robin's iPhone")
    registry.register(TOKEN_B, "sandbox", "robin", "Robin's iPad", muted=["pets"])
    registry.register(TOKEN_C, "production", "morgan", "Morgan's iPhone", muted=["pets", "doorbell"])
    return registry


def tokens(devices):
    return [d.token for d in devices]


def test_everyone_gets_a_notification_sent_to_nobody_in_particular():
    assert tokens(phones().targets()) == [TOKEN_A, TOKEN_B, TOKEN_C]


def test_a_notification_goes_to_the_people_named():
    assert tokens(phones().targets(["morgan"])) == [TOKEN_C]
    assert tokens(phones().targets(["robin", "morgan"])) == [TOKEN_A, TOKEN_B, TOKEN_C]
    assert phones().targets([]) == []


def test_a_muted_kind_skips_that_phone_only():
    assert tokens(phones().targets(kind="pets")) == [TOKEN_A]
    assert tokens(phones().targets(kind="doorbell")) == [TOKEN_A, TOKEN_B]
    assert tokens(phones().targets(["morgan"], kind="door")) == [TOKEN_C]


def test_registering_again_replaces_what_was_known():
    registry = phones()
    registry.register(TOKEN_B.upper(), "production", "morgan", "The iPad", muted=["door", "door"], now="2026-12-09T22:00:00+00:00")
    device = registry.devices[TOKEN_B]
    assert len(registry.devices) == 3
    assert (device.person, device.environment, device.name, device.muted) == ("morgan", "production", "The iPad", ("door",))
    assert device.updated == "2026-12-09T22:00:00+00:00"


def test_registering_refuses_a_bad_token_or_environment():
    registry = Registry()
    with pytest.raises(PushError):
        registry.register("nope", "production", "robin")
    with pytest.raises(PushError, match="production or sandbox"):
        registry.register(TOKEN_A, "testflight", "robin")
    assert registry.devices == {}


def test_unregistering_forgets_the_phone():
    registry = phones()
    assert registry.unregister(TOKEN_A) is True
    assert registry.unregister(TOKEN_A) is False
    assert registry.unregister("not a token") is False
    assert tokens(registry.targets()) == [TOKEN_B, TOKEN_C]


def test_the_phones_survive_being_stored():
    stored = json.loads(json.dumps(phones().to_stored()))
    assert Registry.from_stored(stored).devices == phones().devices


def test_a_damaged_stored_phone_is_dropped_and_the_rest_kept():
    stored = phones().to_stored()
    stored["devices"][0]["token"] = "damaged"
    del stored["devices"][1]["person"]
    assert tokens(Registry.from_stored(stored).targets()) == [TOKEN_C]
    assert Registry.from_stored(None).devices == {}


# MARK: the notification

def test_the_payload_of_a_doorbell_ring():
    note = Notification(title="Front door", message="Someone is at the door", kind="doorbell", link="camera",
                        urgency="time-sensitive", image="camera.front_door", data={"ring": 7})
    assert note.payload() == {
        "aps": {
            "alert": {"title": "Front door", "body": "Someone is at the door"},
            "interruption-level": "time-sensitive",
            "sound": "default",
            "category": "doorbell",
            "thread-id": "doorbell",
            "mutable-content": 1,
        },
        "kind": "doorbell", "link": "camera", "image": "camera.front_door", "ring": 7,
    }
    assert json.loads(note.body()) == note.payload()


def test_the_plainest_payload():
    assert Notification(title="Hello", sound=False).payload() == {
        "aps": {"alert": {"title": "Hello"}, "interruption-level": "active"},
    }


def test_data_cannot_replace_the_named_fields():
    note = Notification(title="Hello", link="door", data={"aps": {"alert": "Gotcha"}, "link": "unlock", "kind": "doorbell"})
    payload = note.payload()
    assert payload["aps"]["alert"] == {"title": "Hello"}
    assert payload["link"] == "door"
    assert "kind" not in payload and "category" not in payload["aps"]


def test_words_outside_ascii_are_sent_as_they_are():
    assert "Robin’s Office".encode() in Notification(title="Robin’s Office").body()


@pytest.mark.parametrize("fields, says", [
    ({"title": "  "}, "needs a title"),
    ({"title": "Hello", "urgency": "critical"}, "urgency"),
    ({"title": "Hello", "collapse": "x" * 65}, "collapse id"),
    ({"title": "Hello", "collapse": ""}, "collapse id"),
    ({"title": "Hello", "expires": -1}, "expires"),
])
def test_a_notification_that_cannot_be_sent_is_refused(fields, says):
    with pytest.raises(PushError, match=says):
        Notification(**fields)


def test_a_notification_too_big_for_apple_is_refused():
    with pytest.raises(PushError, match="4096"):
        Notification(title="Hello", message="x" * 5000).body()
    with pytest.raises(PushError, match="plain"):
        Notification(title="Hello", data={"when": object()}).body()


def test_the_headers():
    note = Notification(title="Hello", collapse="front-door-open", expires=120)
    assert note.headers("com.example.app", "signed", now=1000.9) == {
        "authorization": "bearer signed",
        "apns-topic": "com.example.app",
        "apns-push-type": "alert",
        "apns-priority": "10",
        "apns-expiration": "1120",
        "apns-collapse-id": "front-door-open",
    }


def test_a_passive_notification_may_wait_and_one_try_means_no_expiry_date():
    headers = Notification(title="Hello", urgency="passive", expires=0).headers("com.example.app", "signed", now=1000)
    assert headers["apns-priority"] == "5"
    assert headers["apns-expiration"] == "0"
    assert "apns-collapse-id" not in headers


# MARK: the signing token

def test_the_token_is_signed_with_the_key_and_names_the_key_and_the_team(key):
    pem, public = key
    bearer = ProviderToken(pem, "KEY1234567", "TEAM123456").bearer(1_800_000_000)
    assert jwt.get_unverified_header(bearer) == {"alg": "ES256", "kid": "KEY1234567", "typ": "JWT"}
    claims = jwt.decode(bearer, public, algorithms=["ES256"], options={"verify_iat": False})
    assert claims == {"iss": "TEAM123456", "iat": 1_800_000_000}


def test_one_token_is_kept_for_fifty_minutes(key):
    token = ProviderToken(key[0], "KEY1234567", "TEAM123456")
    first = token.bearer(1000)
    assert token.bearer(1000 + apns.TOKEN_LIFE - 1) == first
    later = token.bearer(1000 + apns.TOKEN_LIFE)
    assert later != first
    assert jwt.decode(later, key[1], algorithms=["ES256"], options={"verify_iat": False})["iat"] == 1000 + apns.TOKEN_LIFE


def test_a_new_token_is_signed_when_apple_says_it_expired_or_the_clock_went_back(key):
    token = ProviderToken(key[0], "KEY1234567", "TEAM123456")
    first = token.bearer(5000)
    token.expire()
    assert token.bearer(5001) != first
    assert jwt.decode(token.bearer(100), key[1], algorithms=["ES256"], options={"verify_iat": False})["iat"] == 100


def test_a_key_that_is_not_a_key_says_so():
    with pytest.raises(PushError, match="could not sign"):
        ProviderToken("not a key", "KEY1234567", "TEAM123456").bearer(1000)


# MARK: Apple's answers

def test_the_reason_is_read_from_apples_reply():
    assert reason_of(b'{"reason":"BadDeviceToken"}') == "BadDeviceToken"
    assert reason_of('{"reason":"Unregistered","timestamp":1}') == "Unregistered"
    for nothing in (b"", b"<html>", b"[]", b'{"reason":5}', None):
        assert reason_of(nothing) is None


@pytest.mark.parametrize("status, reason, means", [
    (200, None, "sent"),
    (410, "Unregistered", "gone"),
    (410, "ExpiredToken", "gone"),
    (400, "BadDeviceToken", "gone"),
    (400, "DeviceTokenNotForTopic", "gone"),
    (400, "PayloadEmpty", "failed"),
    (403, "ExpiredProviderToken", "expired"),
    (403, "InvalidProviderToken", "failed"),
    (429, "TooManyRequests", "retry"),
    (429, "TooManyProviderTokenUpdates", "failed"),
    (500, "InternalServerError", "retry"),
    (503, "ServiceUnavailable", "retry"),
    (404, None, "failed"),
])
def test_what_apples_answer_means(status, reason, means):
    assert outcome(status, reason) == means
