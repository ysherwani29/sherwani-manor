"""Apple's push service (APNs) as the Hearthside app uses it, with no Home Assistant imports:
the settings, the phones that have registered, what a notification looks like on the wire, the token
that signs each request, and what Apple's answers mean. `__init__.py` does the sending.

Apple's side is described at
https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns
"""
from __future__ import annotations

import json
import re
from dataclasses import dataclass, field

import jwt

# Where a phone's token is good. An app run from Xcode gets a sandbox token; one from TestFlight or
# the App Store gets a production token. A token sent to the other host is refused.
HOSTS = {
    "production": "https://api.push.apple.com",
    "sandbox": "https://api.sandbox.push.apple.com",
}
# How hard a notification interrupts (iOS's interruption levels). "time-sensitive" breaks through a
# Focus; "passive" arrives silently.
URGENCIES = ("passive", "active", "time-sensitive")

# Apple refuses a signing token older than an hour, and refuses a sender that makes a new one more
# often than every 20 minutes. One is kept for 50 minutes.
TOKEN_LIFE = 50 * 60
# Apple's limits on a notification's size and on the id that lets one replace another, in bytes.
MAX_PAYLOAD = 4096
MAX_COLLAPSE = 64


class PushError(ValueError):
    """A setting or a request that can't be used, said in words fit for the log or the caller."""


@dataclass(frozen=True)
class Settings:
    """What hearthside_push.yaml says."""

    key_file: str
    key_id: str
    team_id: str
    topic: str
    # Who a phone can belong to: the key used in "to" -> their person entity.
    people: dict[str, str]

    @classmethod
    def from_dict(cls, data) -> Settings:
        if not isinstance(data, dict):
            raise PushError("hearthside_push.yaml is empty")
        values = {}
        for name in ("key_file", "key_id", "team_id", "topic"):
            value = data.get(name)
            if not isinstance(value, str) or not value.strip():
                raise PushError(f"hearthside_push.yaml has no {name}")
            values[name] = value.strip()
        people = data.get("people")
        if not isinstance(people, dict) or not people:
            raise PushError("hearthside_push.yaml lists no people")
        for key, entity_id in people.items():
            if not isinstance(key, str) or not isinstance(entity_id, str) or not entity_id.startswith("person."):
                raise PushError(f"hearthside_push.yaml: {key!r} needs a person entity, such as person.robin")
        return cls(people=dict(people), **values)


def clean_token(raw) -> str:
    """A phone's device token as lower-case hex. Apple doesn't promise its length, only that it is hex."""
    token = re.sub(r"[\s<>]", "", str(raw)).lower()
    if not re.fullmatch(r"[0-9a-f]{64,200}", token):
        raise PushError("That is not a device token")
    return token


def short(token: str) -> str:
    """The end of a device token, enough to tell phones apart in the log without writing it out."""
    return "…" + token[-6:]


@dataclass(frozen=True)
class Device:
    """One phone or iPad that asked for notifications."""

    token: str
    environment: str
    # The key of the person it belongs to (see `Settings.people`).
    person: str
    name: str = ""
    # The kinds of notification its owner has turned off on it.
    muted: tuple[str, ...] = ()
    # When it last registered (ISO 8601). The app registers every time it opens.
    updated: str = ""

    def as_dict(self) -> dict:
        return {"token": self.token, "environment": self.environment, "person": self.person,
                "name": self.name, "muted": list(self.muted), "updated": self.updated}


class Registry:
    """The phones that have registered, by device token."""

    def __init__(self, devices: list[Device] | None = None):
        self.devices: dict[str, Device] = {d.token: d for d in devices or []}

    @classmethod
    def from_stored(cls, data) -> Registry:
        """Reads what `to_stored` wrote. An entry that no longer makes sense is dropped, not fatal."""
        devices = []
        for item in (data or {}).get("devices", []):
            try:
                devices.append(Device(
                    token=clean_token(item["token"]), environment=_environment(item["environment"]),
                    person=str(item["person"]), name=str(item.get("name", "")),
                    muted=tuple(str(k) for k in item.get("muted", [])), updated=str(item.get("updated", ""))))
            except (KeyError, TypeError, PushError):
                continue
        return cls(devices)

    def to_stored(self) -> dict:
        return {"devices": [d.as_dict() for d in self.devices.values()]}

    def register(self, token, environment: str, person: str, name: str = "", muted=(), now: str = "") -> Device:
        """Adds a phone, or replaces what was known about it: registering again is how a phone changes
        its owner's choices."""
        device = Device(token=clean_token(token), environment=_environment(environment), person=person,
                        name=name.strip(), muted=tuple(dict.fromkeys(muted)), updated=now)
        self.devices[device.token] = device
        return device

    def unregister(self, token) -> bool:
        """Forgets a phone. False when it wasn't known."""
        try:
            return self.devices.pop(clean_token(token), None) is not None
        except PushError:
            return False

    def targets(self, to: list[str] | None = None, kind: str | None = None) -> list[Device]:
        """The phones a notification goes to: those of the people in `to` (everyone's when it is
        None), leaving out any whose owner turned this kind off."""
        return [d for d in self.devices.values()
                if (to is None or d.person in to) and (kind is None or kind not in d.muted)]


def _environment(value) -> str:
    if value not in HOSTS:
        raise PushError("The environment is production or sandbox")
    return value


@dataclass(frozen=True)
class Notification:
    """One notification, as an automation asks for it."""

    title: str
    message: str = ""
    # What it is about ("doorbell", "pets"). The app decides the buttons from it, iOS groups by it,
    # and a person can turn a kind off on their phone.
    kind: str | None = None
    # Where a tap opens the app: one of the app's links ("camera", "door", "shades", "home").
    link: str | None = None
    urgency: str = "active"
    # A camera entity whose picture the phone fetches from Home Assistant and shows. The picture
    # itself never goes through Apple.
    image: str | None = None
    # A later notification with the same id replaces this one on the phone.
    collapse: str | None = None
    sound: bool = True
    # How long Apple keeps trying a phone that is off or out of reach, in seconds. 0: one try only.
    expires: int = 3600
    # Anything else the app should get.
    data: dict = field(default_factory=dict)

    def __post_init__(self):
        if not self.title.strip():
            raise PushError("A notification needs a title")
        if self.urgency not in URGENCIES:
            raise PushError("The urgency is " + ", ".join(URGENCIES[:-1]) + " or " + URGENCIES[-1])
        if self.collapse is not None and not 0 < len(self.collapse.encode()) <= MAX_COLLAPSE:
            raise PushError(f"The collapse id is 1 to {MAX_COLLAPSE} bytes")
        if self.expires < 0:
            raise PushError("expires is in seconds, 0 or more")

    def payload(self) -> dict:
        alert = {"title": self.title}
        if self.message:
            alert["body"] = self.message
        aps: dict = {"alert": alert, "interruption-level": self.urgency}
        if self.sound:
            aps["sound"] = "default"
        if self.kind:
            aps["category"] = self.kind
            aps["thread-id"] = self.kind
        if self.image:
            # Lets the app's notification extension run, to fetch the picture before it shows.
            aps["mutable-content"] = 1
        # The named fields win over anything of the same name in `data`.
        payload = {**self.data, "aps": aps}
        for name in ("kind", "link", "image"):
            value = getattr(self, name)
            if value:
                payload[name] = value
            else:
                payload.pop(name, None)
        return payload

    def body(self) -> bytes:
        """The payload as Apple takes it."""
        try:
            body = json.dumps(self.payload(), separators=(",", ":"), ensure_ascii=False).encode()
        except (TypeError, ValueError) as err:
            raise PushError(f"data must be plain text, numbers and lists: {err}") from err
        if len(body) > MAX_PAYLOAD:
            raise PushError(f"The notification is {len(body)} bytes; Apple takes {MAX_PAYLOAD} at most")
        return body

    def headers(self, topic: str, bearer: str, now: float) -> dict[str, str]:
        headers = {
            "authorization": f"bearer {bearer}",
            "apns-topic": topic,
            "apns-push-type": "alert",
            # 10 delivers at once; a passive notification may wait for the phone to wake.
            "apns-priority": "5" if self.urgency == "passive" else "10",
            "apns-expiration": str(int(now) + self.expires) if self.expires else "0",
        }
        if self.collapse:
            headers["apns-collapse-id"] = self.collapse
        return headers


class ProviderToken:
    """The token that proves to Apple who is sending: a JWT signed with the team's push key."""

    def __init__(self, key_pem: str, key_id: str, team_id: str):
        self._key = key_pem
        self._key_id = key_id
        self._team_id = team_id
        self._bearer: str | None = None
        self._made = 0.0

    def bearer(self, now: float) -> str:
        if self._bearer is None or not 0 <= now - self._made < TOKEN_LIFE:
            try:
                self._bearer = jwt.encode({"iss": self._team_id, "iat": int(now)}, self._key,
                                          algorithm="ES256", headers={"kid": self._key_id})
            except Exception as err:  # PyJWT and cryptography raise several kinds for a bad key
                raise PushError(f"The push key could not sign: {err}") from err
            self._made = now
        return self._bearer

    def expire(self) -> None:
        """Makes the next request sign a new token: Apple said this one is too old."""
        self._bearer = None


def reason_of(body) -> str | None:
    """Why Apple refused a notification, from its reply: {"reason": "BadDeviceToken"}."""
    try:
        reason = json.loads(body).get("reason")
    except (TypeError, ValueError, AttributeError):
        return None
    return reason if isinstance(reason, str) else None


def outcome(status: int, reason: str | None) -> str:
    """What Apple's answer means for the phone it was about.

    sent    Apple took it.
    gone    The token is no use any more (the app was deleted, or it is another app's or the other
            environment's): forget the phone. The app registers again when it is next opened.
    expired The signing token is too old: sign a new one and try again.
    retry   Apple is busy or unwell: try once more.
    failed  Anything else, such as a wrong key. Trying again won't help.
    """
    if status == 200:
        return "sent"
    if status == 410 or (status == 400 and reason in ("BadDeviceToken", "DeviceTokenNotForTopic")):
        return "gone"
    if status == 403 and reason == "ExpiredProviderToken":
        return "expired"
    # Not TooManyProviderTokenUpdates, which is also a 429: that one means stop signing new tokens.
    if (status == 429 and reason == "TooManyRequests") or status >= 500:
        return "retry"
    return "failed"
