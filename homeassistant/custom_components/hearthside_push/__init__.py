"""Hearthside Push: notifications to the Hearthside app, sent straight to Apple from here.

Turned on by a `hearthside_push:` line in configuration.yaml. Its settings (the push key's file and
id, the team, the app, the people) are in /config/hearthside_push.yaml, and Apple's push key (a .p8
file) sits beside it. After editing the settings, run the action `hearthside_push.reload`.

Actions:
- hearthside_push.register: the app calls this each time it opens, with the phone's device token.
  The phone belongs to the person whose Home Assistant user made the call, unless it names one.
- hearthside_push.unregister: the app calls this on signing out.
- hearthside_push.send: automations call this. `to` is a list of people's keys; left out, everyone.
- hearthside_push.reload: read hearthside_push.yaml and the key again.

The phones are kept in Home Assistant's own storage (.storage/hearthside_push), not in a file to edit.
"""
from __future__ import annotations

import asyncio
import logging
import time
from pathlib import Path

import httpx
import voluptuous as vol
import yaml

from homeassistant.core import HomeAssistant, ServiceCall, ServiceResponse, SupportsResponse
from homeassistant.exceptions import HomeAssistantError, ServiceValidationError
from homeassistant.helpers import config_validation as cv
from homeassistant.helpers.httpx_client import create_async_httpx_client
from homeassistant.helpers.storage import Store
from homeassistant.util import dt as dt_util
from homeassistant.util.ssl import SSL_ALPN_HTTP11_HTTP2

from .apns import (
    HOSTS,
    URGENCIES,
    Device,
    Notification,
    ProviderToken,
    PushError,
    Registry,
    Settings,
    outcome,
    reason_of,
    short,
)

_LOGGER = logging.getLogger(__name__)

DOMAIN = "hearthside_push"
SETTINGS_FILE = "hearthside_push.yaml"
STORAGE_VERSION = 1
# How long Apple is given to answer, and how long to wait before the one second try.
TIMEOUT = 10
RETRY_AFTER = 1

REGISTER = vol.Schema({
    vol.Required("token"): cv.string,
    vol.Optional("environment", default="production"): vol.In(tuple(HOSTS)),
    vol.Optional("person"): cv.string,
    vol.Optional("name", default=""): cv.string,
    vol.Optional("muted", default=list): vol.All(cv.ensure_list, [cv.string]),
})
UNREGISTER = vol.Schema({vol.Required("token"): cv.string})
SEND = vol.Schema({
    vol.Optional("to"): vol.All(cv.ensure_list, [cv.string]),
    vol.Required("title"): cv.string,
    vol.Optional("message", default=""): cv.string,
    vol.Optional("kind"): cv.string,
    vol.Optional("link"): cv.string,
    vol.Optional("urgency", default="active"): vol.In(URGENCIES),
    vol.Optional("image"): cv.entity_id,
    vol.Optional("collapse"): cv.string,
    vol.Optional("sound", default=True): cv.boolean,
    vol.Optional("expires", default=3600): vol.All(vol.Coerce(int), vol.Range(min=0)),
    vol.Optional("data", default=dict): dict,
})


async def async_setup(hass: HomeAssistant, config: dict) -> bool:
    if DOMAIN not in config:
        return True
    push = Push(hass)
    await push.async_load_devices()
    # Bad settings or a missing key don't stop Home Assistant starting: the actions say what is
    # wrong, and hearthside_push.reload picks up the fix.
    await push.async_load_settings()
    hass.data[DOMAIN] = push

    async def reload(call: ServiceCall) -> None:
        if not await push.async_load_settings():
            raise HomeAssistantError(f"Push is not set up: {push.problem}")

    hass.services.async_register(DOMAIN, "register", push.async_register, schema=REGISTER,
                                 supports_response=SupportsResponse.OPTIONAL)
    hass.services.async_register(DOMAIN, "unregister", push.async_unregister, schema=UNREGISTER)
    hass.services.async_register(DOMAIN, "send", push.async_send, schema=SEND,
                                 supports_response=SupportsResponse.OPTIONAL)
    hass.services.async_register(DOMAIN, "reload", reload)
    return True


def _read_files(config_dir: str) -> tuple[Settings, ProviderToken]:
    """Reads the settings and the key, and signs once to prove the key works."""
    folder = Path(config_dir)
    try:
        with open(folder / SETTINGS_FILE, encoding="utf-8") as f:
            settings = Settings.from_dict(yaml.safe_load(f))
    except OSError as err:
        raise PushError(f"{SETTINGS_FILE} could not be read: {err.strerror}") from err
    except yaml.YAMLError as err:
        raise PushError(f"{SETTINGS_FILE} is not valid YAML: {err}") from err
    try:
        key = (folder / settings.key_file).read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as err:
        raise PushError(f"The push key {settings.key_file} could not be read") from err
    token = ProviderToken(key, settings.key_id, settings.team_id)
    token.bearer(time.time())
    return settings, token


def _make_client(hass: HomeAssistant) -> httpx.AsyncClient:
    """One connection to Apple, kept open between notifications. Apple only speaks HTTP/2."""
    return create_async_httpx_client(hass, alpn_protocols=SSL_ALPN_HTTP11_HTTP2)


class Push:
    """Keeps the phones that registered, and sends them notifications."""

    def __init__(self, hass: HomeAssistant):
        self.hass = hass
        self.registry = Registry()
        self.settings: Settings | None = None
        self.token: ProviderToken | None = None
        # Why push can't send, in words. None once the settings and the key have loaded.
        self.problem: str | None = "not loaded yet"
        self._store: Store = Store(hass, STORAGE_VERSION, DOMAIN)
        self._client: httpx.AsyncClient | None = None

    async def async_load_devices(self) -> None:
        self.registry = Registry.from_stored(await self._store.async_load())

    async def async_load_settings(self) -> bool:
        """Reads hearthside_push.yaml and the key. On a mistake the last good settings stay in use."""
        try:
            settings, token = await self.hass.async_add_executor_job(_read_files, self.hass.config.config_dir)
        except PushError as err:
            if self.settings is None:
                self.problem = str(err)
                _LOGGER.error("Push notifications are off: %s", err)
            else:
                _LOGGER.error("%s was not loaded, keeping the last settings: %s", SETTINGS_FILE, err)
            return False
        self.settings, self.token, self.problem = settings, token, None
        return True

    def _ready(self) -> Settings:
        if self.settings is None:
            raise HomeAssistantError(f"Push is not set up: {self.problem}")
        return self.settings

    async def _save(self) -> None:
        await self._store.async_save(self.registry.to_stored())

    def _caller(self, call: ServiceCall, settings: Settings) -> str | None:
        """The key of the person whose Home Assistant user made the call."""
        user_id = call.context.user_id
        if not user_id:
            return None
        for key, entity_id in settings.people.items():
            state = self.hass.states.get(entity_id)
            if state is not None and state.attributes.get("user_id") == user_id:
                return key
        return None

    async def async_register(self, call: ServiceCall) -> ServiceResponse:
        settings = self._ready()
        person = call.data.get("person") or self._caller(call, settings)
        if person is None:
            raise ServiceValidationError(
                "This Home Assistant user is not one of the people in hearthside_push.yaml: say whose phone it is")
        if person not in settings.people:
            raise ServiceValidationError(f"{person} is not one of the people in hearthside_push.yaml")
        try:
            device = self.registry.register(
                call.data["token"], call.data["environment"], person, call.data["name"], call.data["muted"],
                now=dt_util.utcnow().isoformat())
        except PushError as err:
            raise ServiceValidationError(str(err)) from err
        await self._save()
        _LOGGER.debug("Registered %s for %s (%s)", short(device.token), person, device.environment)
        if call.return_response:
            return {"person": person, "environment": device.environment, "muted": list(device.muted)}
        return None

    async def async_unregister(self, call: ServiceCall) -> None:
        if self.registry.unregister(call.data["token"]):
            await self._save()

    async def async_send(self, call: ServiceCall) -> ServiceResponse:
        settings = self._ready()
        data = dict(call.data)
        to = data.pop("to", None)
        for person in to or []:
            if person not in settings.people:
                raise ServiceValidationError(f"{person} is not one of the people in hearthside_push.yaml")
        try:
            note = Notification(**data)
            body = note.body()
        except PushError as err:
            raise ServiceValidationError(str(err)) from err

        devices = self.registry.targets(to, note.kind)
        results = await asyncio.gather(*(self._send_one(settings, device, note, body) for device in devices))
        gone = [device for device, result in zip(devices, results) if result == "gone"]
        for device in gone:
            self.registry.unregister(device.token)
        if gone:
            await self._save()
        counts = {"sent": results.count("sent"), "failed": results.count("failed"), "removed": len(gone)}
        if not devices:
            _LOGGER.debug("Nobody to send %r to", note.title)
        if call.return_response:
            return counts
        return None

    async def _send_one(self, settings: Settings, device: Device, note: Notification, body: bytes) -> str:
        """Sends to one phone: "sent", "gone" (forget the phone) or "failed"."""
        if self._client is None:
            self._client = _make_client(self.hass)
        url = f"{HOSTS[device.environment]}/3/device/{device.token}"
        result, why = "failed", None
        for attempt in (1, 2):
            now = time.time()
            try:
                headers = note.headers(settings.topic, self.token.bearer(now), now)
                response = await self._client.post(url, content=body, headers=headers, timeout=TIMEOUT)
            except PushError as err:
                result, why = "failed", str(err)
            except httpx.HTTPError as err:
                result, why = "retry", f"{type(err).__name__} {err}".strip()
            else:
                why = reason_of(response.content) or f"HTTP {response.status_code}"
                result = outcome(response.status_code, why)
            if result == "expired":
                self.token.expire()
            if result not in ("expired", "retry") or attempt == 2:
                break
            if result == "retry":
                await asyncio.sleep(RETRY_AFTER)
        if result == "sent":
            return "sent"
        if result == "gone":
            _LOGGER.info("Forgot %s's phone %s (%s): Apple says %s",
                         device.person, device.name, short(device.token), why)
            return "gone"
        _LOGGER.warning("A notification did not reach %s's phone %s (%s): %s",
                        device.person, device.name, short(device.token), why)
        return "failed"
