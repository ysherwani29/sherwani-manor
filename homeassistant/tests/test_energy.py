"""The energy costs: the sums, the settings, and the example settings. No Home Assistant needed:
    uvx --with pyyaml pytest tests/test_energy.py
"""
from datetime import date, datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

import pytest
import yaml

from cost import Cost, Rate, Row, SettingsError, changed, read_settings, work_out

ROOT = Path(__file__).resolve().parents[1]
NEW_YORK = ZoneInfo("America/New_York")


def at(*when):
    return datetime(*when, tzinfo=NEW_YORK).timestamp()


def cost(*rates):
    return Cost("home_power", "Home", "opower:x", rates or (Rate(date(2026, 11, 4), 0.5, 2.4),))


def hours(day, count, kwh=1.0):
    first = datetime(*day, tzinfo=NEW_YORK).timestamp()
    return [(first + 3600 * n, kwh) for n in range(count)]


def test_the_settings_file_gives_the_bill():
    """The example in the file: 30 days, 300 kWh, $120."""
    [main] = read_settings(yaml.safe_load((ROOT / "hearthside_energy.yaml").read_text()))
    assert main.usage == "opower:utility_elec_0000000000_energy_consumption"
    days = [(datetime(2026, 2, 1, tzinfo=NEW_YORK) + timedelta(days=n)).timestamp() for n in range(30)]
    rows = work_out(main, [(day, 300 / 30) for day in days], NEW_YORK)
    assert rows[-1].sum == pytest.approx(120, abs=0.005)


def test_a_days_fixed_charge_is_shared_by_its_hours():
    rows = work_out(cost(), hours((2026, 12, 1), 24), NEW_YORK)
    assert [row.state for row in rows] == pytest.approx([0.6] * 24)
    assert rows[-1].sum == pytest.approx(24 * 0.5 + 2.4)


def test_a_day_that_comes_whole_has_its_whole_fixed_charge():
    [row] = work_out(cost(), [(at(2026, 12, 1), 10)], NEW_YORK)
    assert row.state == pytest.approx(5 + 2.4)


@pytest.mark.parametrize("day, length", [((2026, 11, 1), 25), ((2026, 3, 8), 23)])
def test_days_when_the_clocks_change_pay_once(day, length):
    rows = work_out(cost(), hours(day, length, kwh=0), NEW_YORK)
    assert rows[-1].sum == pytest.approx(2.4)


def test_days_are_new_yorks_not_utcs():
    rows = work_out(cost(), [(at(2026, 12, 1, 22), 0), (at(2026, 12, 1, 23), 0)], NEW_YORK)
    assert rows[-1].sum == pytest.approx(2.4)


def test_a_new_rate_starts_on_its_day_and_leaves_earlier_days_alone():
    both = cost(Rate(date(2026, 11, 4), 0.5, 0), Rate(date(2026, 12, 8), 1, 0))
    rows = work_out(both, [(at(2026, 1, 1), 1), (at(2026, 12, 7, 23), 1), (at(2026, 12, 8), 1)], NEW_YORK)
    assert [row.state for row in rows] == [0.5, 0.5, 1]


def test_usage_out_of_order_is_put_in_order():
    rows = work_out(cost(), [(at(2026, 12, 2), 1), (at(2026, 12, 1), 2)], NEW_YORK)
    assert [row.start for row in rows] == [at(2026, 12, 1), at(2026, 12, 2)]


def test_only_new_or_changed_rows_are_written():
    rows = [Row(1, 1, 1), Row(2, 1, 2), Row(3, 1, 3)]
    assert changed(rows, {1: (1, 1 + 1e-9), 2: (1, 5)}) == rows[1:]
    assert changed(rows, {row.start: (row.state, row.sum) for row in rows}) == []


GOOD = {"name": "Main", "usage": "opower:x", "rates": [{"from": date(2026, 1, 1), "per_kwh": 0.3, "per_day": 1}]}


def test_rates_are_put_in_order():
    rates = [{"from": date(2026, 2, 1), "per_kwh": 2, "per_day": 0}, *GOOD["rates"]]
    [found] = read_settings({"costs": {"main": {**GOOD, "rates": rates}}})
    assert [rate.start.month for rate in found.rates] == [1, 2]


@pytest.mark.parametrize("raw", [
    None, [], {}, {"costs": {}}, {"costs": {"main": None}}, {"costs": {"Main House": GOOD}},
    {"costs": {"main_": GOOD}}, {"costs": {"main": {**GOOD, "name": ""}}}, {"costs": {"main": {**GOOD, "usage": 3}}},
    {"costs": {"main": {**GOOD, "rates": []}}}, {"costs": {"main": {**GOOD, "rates": GOOD["rates"] * 2}}},
    *({"costs": {"main": {**GOOD, "rates": [{**GOOD["rates"][0], **wrong}]}}} for wrong in (
        {"from": "2026-01-01"}, {"from": datetime(2026, 1, 1)}, {"per_kwh": None}, {"per_kwh": -1},
        {"per_day": True}, {"per_day": float("nan")})),
])
def test_wrong_settings_are_refused(raw):
    with pytest.raises(SettingsError):
        read_settings(raw)
