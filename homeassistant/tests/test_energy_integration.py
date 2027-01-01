"""The energy costs in a real (test) Home Assistant with its recorder: the statistic that is stored.

Needs pytest-homeassistant-custom-component; the sums' own tests (test_energy.py) don't.
"""
from datetime import datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

import pytest

pytest.importorskip("pytest_homeassistant_custom_component")

from homeassistant.components.recorder import get_instance  # noqa: E402
from homeassistant.components.recorder.models import StatisticMeanType  # noqa: E402
from homeassistant.components.recorder.statistics import (  # noqa: E402
    async_add_external_statistics,
    list_statistic_ids,
    statistics_during_period,
)
from homeassistant.exceptions import HomeAssistantError  # noqa: E402
from homeassistant.setup import async_setup_component  # noqa: E402
from homeassistant.util import dt as dt_util  # noqa: E402
from pytest_homeassistant_custom_component.common import async_fire_time_changed  # noqa: E402
from pytest_homeassistant_custom_component.components.recorder.common import (  # noqa: E402
    async_wait_recording_done,
)

import custom_components.hearthside_energy as hearthside_energy  # noqa: E402

USAGE = "opower:utility_elec_1_energy_consumption"
OWN = "hearthside_energy:home_power_cost"
NEW_YORK = ZoneInfo("America/New_York")
SETTINGS = """
costs:
  home_power:
    name: Home electricity cost
    usage: {usage}
    rates:
      - from: 2026-01-01
        per_kwh: {per_kwh}
        per_day: 2.4
"""


@pytest.fixture(autouse=True)
def auto_enable_custom_integrations(recorder_mock, enable_custom_integrations):
    yield


@pytest.fixture(autouse=True)
async def settings(hass):
    await hass.config.async_set_time_zone("America/New_York")
    path = Path(hass.config.config_dir) / hearthside_energy.SETTINGS_FILE

    def write(text=None, per_kwh=0.5, usage=USAGE):
        path.write_text(text if text is not None else SETTINGS.format(per_kwh=per_kwh, usage=usage))
    write()
    yield write
    path.unlink(missing_ok=True)


async def use(hass, hours, first=0, kwh=1.0):
    """The utility sends `hours` hours of usage, from hour `first` of Dec 1 2026."""
    start = datetime(2026, 12, 1, tzinfo=NEW_YORK)
    async_add_external_statistics(
        hass,
        {"mean_type": StatisticMeanType.NONE, "has_sum": True, "name": "Usage", "source": "opower",
         "statistic_id": USAGE, "unit_class": "energy", "unit_of_measurement": "kWh"},
        [{"start": start + timedelta(hours=n), "state": kwh, "sum": kwh * (n + 1)}
         for n in range(first, first + hours)])
    await async_wait_recording_done(hass)


async def costs(hass):
    await hass.async_block_till_done(wait_background_tasks=True)  # the hourly look runs in the background
    await async_wait_recording_done(hass)
    found = await get_instance(hass).async_add_executor_job(
        statistics_during_period, hass, dt_util.utc_from_timestamp(0), None, {OWN}, "hour", None, {"state", "sum"})
    return found.get(OWN, [])


async def set_up(hass):
    assert await async_setup_component(hass, "hearthside_energy", {"hearthside_energy": None})
    await hass.async_block_till_done()


async def test_past_usage_gets_a_cost_at_the_start(hass):
    await use(hass, 24)
    await set_up(hass)
    rows = await costs(hass)
    assert len(rows) == 24
    assert rows[-1]["sum"] == pytest.approx(24 * 0.5 + 2.4)
    [about] = await get_instance(hass).async_add_executor_job(list_statistic_ids, hass, {OWN})
    assert (about["name"], about["has_sum"]) == ("Home electricity cost", True)
    assert about["statistics_unit_of_measurement"] == hass.config.currency


async def test_new_usage_gets_a_cost_within_the_hour(hass):
    await use(hass, 12)
    await set_up(hass)
    assert (await costs(hass))[-1]["sum"] == pytest.approx(12 * 0.5 + 2.4)
    await use(hass, 12, first=12)
    async_fire_time_changed(hass, dt_util.utcnow() + hearthside_energy.LOOK_EVERY + timedelta(seconds=1))
    rows = await costs(hass)
    # The day's fixed charge is now shared by 24 hours, not charged twice.
    assert [row["state"] for row in rows] == pytest.approx([0.6] * 24)
    assert rows[-1]["sum"] == pytest.approx(24 * 0.5 + 2.4)


async def test_nothing_is_written_when_nothing_is_new(hass, monkeypatch):
    await use(hass, 24)
    await set_up(hass)
    await costs(hass)
    written = []
    monkeypatch.setattr(hearthside_energy, "async_add_external_statistics", lambda *args: written.append(args))
    async_fire_time_changed(hass, dt_util.utcnow() + hearthside_energy.LOOK_EVERY + timedelta(seconds=1))
    await hass.async_block_till_done(wait_background_tasks=True)
    await hass.services.async_call("hearthside_energy", "reload", blocking=True)
    assert written == []


async def test_a_new_rate_needs_only_a_reload(hass, settings):
    await use(hass, 24)
    await set_up(hass)
    await costs(hass)
    settings(per_kwh=1)
    await hass.services.async_call("hearthside_energy", "reload", blocking=True)
    assert (await costs(hass))[-1]["sum"] == pytest.approx(24 + 2.4)


async def test_a_mistake_in_the_settings_keeps_the_last_good_ones(hass, settings):
    await use(hass, 12)
    await set_up(hass)
    settings("costs: [oops")
    with pytest.raises(HomeAssistantError, match="not valid YAML"):
        await hass.services.async_call("hearthside_energy", "reload", blocking=True)
    await use(hass, 12, first=12)
    async_fire_time_changed(hass, dt_util.utcnow() + hearthside_energy.LOOK_EVERY + timedelta(seconds=1))
    assert len(await costs(hass)) == 24


async def test_no_settings_and_no_usage_do_not_stop_the_start(hass, settings):
    settings("")
    await set_up(hass)
    settings()
    await hass.services.async_call("hearthside_energy", "reload", blocking=True)
    assert await costs(hass) == []


async def test_the_usage_is_never_changed(hass):
    await use(hass, 24)
    await set_up(hass)
    await costs(hass)
    found = await get_instance(hass).async_add_executor_job(
        statistics_during_period, hass, dt_util.utc_from_timestamp(0), None, {USAGE}, "hour", None, {"state", "sum"})
    assert [(row["state"], row["sum"]) for row in found[USAGE]] == [(1.0, n + 1.0) for n in range(24)]
