"""Hearthside Energy: what the house's electricity costs, for Home Assistant's Energy tab.

The utility (through the Opower integration) may send how much was used but a cost of $0, and the Energy tab
takes no fixed price for usage that comes this way. So this works the cost out from the usage and the
rates on the bill, and stores it as a statistic of its own, `hearthside_energy:<key>_cost`, which the
Energy tab is told to use as that usage's cost.

Turned on by a `hearthside_energy:` line in configuration.yaml. The rates are in
/config/hearthside_energy.yaml; after editing it, run the action `hearthside_energy.reload`.

It looks for new usage once an hour (the utility's can arrive a day or two late).
It only reads the usage, and only ever writes its own statistics.
"""
from __future__ import annotations

import asyncio
import logging
from datetime import datetime, timedelta
from pathlib import Path

import yaml

from homeassistant.components.recorder import get_instance
from homeassistant.components.recorder.models import StatisticData, StatisticMeanType, StatisticMetaData
from homeassistant.components.recorder.statistics import (
    async_add_external_statistics,
    get_last_statistics,
    statistics_during_period,
)
from homeassistant.core import HomeAssistant, ServiceCall
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers.event import async_track_time_interval
from homeassistant.helpers.start import async_at_started
from homeassistant.util import dt as dt_util

from .cost import Cost, SettingsError, changed, read_settings, work_out

_LOGGER = logging.getLogger(__name__)

DOMAIN = "hearthside_energy"
SETTINGS_FILE = "hearthside_energy.yaml"
LOOK_EVERY = timedelta(hours=1)


def statistic_id(cost: Cost) -> str:
    return f"{DOMAIN}:{cost.key}_cost"


async def async_setup(hass: HomeAssistant, config: dict) -> bool:
    if DOMAIN not in config:
        return True
    energy = Energy(hass)
    # Bad settings don't stop Home Assistant starting: hearthside_energy.reload picks up the fix.
    await energy.async_load_settings()

    async def reload(call: ServiceCall) -> None:
        if not await energy.async_load_settings():
            raise HomeAssistantError(f"The costs were not changed: {energy.problem}")
        await energy.async_update()

    async def look(_now: datetime) -> None:
        await energy.async_update()

    async def started(_hass: HomeAssistant) -> None:
        await energy.async_update()

    hass.services.async_register(DOMAIN, "reload", reload)
    async_at_started(hass, started)
    async_track_time_interval(hass, look, LOOK_EVERY, cancel_on_shutdown=True)
    return True


def _read_file(config_dir: str) -> list[Cost]:
    try:
        text = (Path(config_dir) / SETTINGS_FILE).read_text(encoding="utf-8")
        return read_settings(yaml.safe_load(text))
    except (OSError, UnicodeDecodeError) as err:
        raise SettingsError(f"{SETTINGS_FILE} could not be read") from err
    except (yaml.YAMLError, ValueError) as err:
        raise SettingsError(f"{SETTINGS_FILE} is not valid YAML: {err}") from err


class Energy:
    """Keeps each cost statistic in step with its usage."""

    def __init__(self, hass: HomeAssistant):
        self.hass = hass
        self.costs: list[Cost] = []
        self.problem: str | None = None
        # Cost key -> the newest usage it was last worked out from. Empty: work everything out.
        self._seen: dict[str, tuple] = {}
        self._lock = asyncio.Lock()

    async def async_load_settings(self) -> bool:
        """Reads hearthside_energy.yaml. On a mistake the last good settings stay in use."""
        try:
            self.costs = await self.hass.async_add_executor_job(_read_file, self.hass.config.config_dir)
        except SettingsError as err:
            self.problem = str(err)
            _LOGGER.error("The energy costs can't be worked out: %s", err)
            return False
        self.problem = None
        self._seen.clear()
        return True

    async def async_update(self) -> None:
        async with self._lock:
            for cost in self.costs:
                await self._async_update(cost)

    async def _async_update(self, cost: Cost) -> None:
        recorder = get_instance(self.hass)
        last = await recorder.async_add_executor_job(
            get_last_statistics, self.hass, 1, cost.usage, False, {"sum"})
        if not last.get(cost.usage):
            _LOGGER.warning("There is no usage yet in %s, so %s has no cost", cost.usage, cost.key)
            return
        newest = (last[cost.usage][0]["start"], last[cost.usage][0]["sum"])
        if self._seen.get(cost.key) == newest:
            return

        own = statistic_id(cost)
        # The cost statistic doesn't exist the first time; asking for it then just leaves it out.
        stored = await recorder.async_add_executor_job(
            statistics_during_period, self.hass, dt_util.utc_from_timestamp(0), None,
            {cost.usage, own}, "hour", {"energy": "kWh"}, {"change", "state", "sum"})
        usage = [(row["start"], row.get("change") or 0.0) for row in stored.get(cost.usage, [])]
        old = {row["start"]: (row.get("state") or 0.0, row.get("sum") or 0.0) for row in stored.get(own, [])}
        rows = changed(work_out(cost, usage, dt_util.get_default_time_zone()), old)
        if rows:
            async_add_external_statistics(
                self.hass,
                StatisticMetaData(
                    mean_type=StatisticMeanType.NONE, has_sum=True, name=cost.name, source=DOMAIN,
                    statistic_id=own, unit_class=None, unit_of_measurement=self.hass.config.currency),
                [StatisticData(start=dt_util.utc_from_timestamp(row.start), state=row.state, sum=row.sum)
                 for row in rows])
            _LOGGER.info("Worked out %s: %d of %d stretches were new or changed", own, len(rows), len(usage))
        self._seen[cost.key] = newest
