"""What electricity cost, from what was used and what the bill charges. No Home Assistant here."""
from __future__ import annotations

import math
import re
from collections import Counter
from collections.abc import Iterable
from dataclasses import dataclass
from datetime import date, datetime, tzinfo

# Sums closer than this are the same: a stored number can differ in its last digits.
SAME = 1e-6


class SettingsError(Exception):
    """hearthside_energy.yaml says something that can't be used."""


@dataclass(frozen=True)
class Rate:
    """What a bill charges, taxes included, from a day until the next rate's."""

    start: date
    per_kwh: float
    per_day: float


@dataclass(frozen=True)
class Cost:
    """One cost to work out: its key, its name, the usage it is worked out from, and its rates."""

    key: str
    name: str
    usage: str
    rates: tuple[Rate, ...]

    def rate_on(self, day: date) -> Rate:
        """The rate on a day. Days before the first rate use the first."""
        found = self.rates[0]
        for rate in self.rates:
            if rate.start <= day:
                found = rate
        return found


@dataclass(frozen=True)
class Row:
    """One stored cost: when it starts, what it cost, and the total up to and including it."""

    start: float
    state: float
    sum: float


def _number(value: object, what: str) -> float:
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or value < 0:
        raise SettingsError(f"{what} must be a number, 0 or more")
    return float(value)


def read_settings(raw: object) -> list[Cost]:
    """The costs in hearthside_energy.yaml, or SettingsError saying what is wrong."""
    costs = raw.get("costs") if isinstance(raw, dict) else None
    if not isinstance(costs, dict) or not costs:
        raise SettingsError("costs: is missing or empty")
    found = []
    for key, entry in costs.items():
        if not isinstance(key, str) or not re.fullmatch(r"[a-z0-9]+(_[a-z0-9]+)*", key):
            raise SettingsError(f"{key!r} must be lower-case letters, numbers and single underscores")
        if not isinstance(entry, dict):
            raise SettingsError(f"{key} has no settings")
        name, usage, rates = entry.get("name"), entry.get("usage"), entry.get("rates")
        if not isinstance(name, str) or not name:
            raise SettingsError(f"{key} needs a name")
        if not isinstance(usage, str) or not usage:
            raise SettingsError(f"{key} needs a usage statistic")
        if not isinstance(rates, list) or not rates:
            raise SettingsError(f"{key} needs at least one rate")
        read = []
        for rate in rates:
            start = rate.get("from") if isinstance(rate, dict) else None
            if type(start) is not date:
                raise SettingsError(f"each rate of {key} needs a from date, like 2026-11-04")
            read.append(Rate(start, _number(rate.get("per_kwh"), f"{key}'s per_kwh"),
                             _number(rate.get("per_day"), f"{key}'s per_day")))
        if len({rate.start for rate in read}) != len(read):
            raise SettingsError(f"{key} has two rates from the same day")
        found.append(Cost(key, name, usage, tuple(sorted(read, key=lambda rate: rate.start))))
    return found


def work_out(cost: Cost, usage: Iterable[tuple[float, float]], zone: tzinfo) -> list[Row]:
    """The cost of each stretch of usage, given as (start, kWh).

    A day's fixed charge is shared equally between that day's stretches: the utility gives recent
    days by the hour and older ones whole. A day that is still arriving has its full charge from its
    first hour, so its earlier hours change as the later ones come in.
    """
    stretches = sorted(usage)
    days = [datetime.fromtimestamp(start, zone).date() for start, _ in stretches]
    share = Counter(days)
    rows, total = [], 0.0
    for (start, kwh), day in zip(stretches, days, strict=True):
        rate = cost.rate_on(day)
        state = kwh * rate.per_kwh + rate.per_day / share[day]
        total += state
        rows.append(Row(start, state, total))
    return rows


def changed(rows: Iterable[Row], stored: dict[float, tuple[float, float]]) -> list[Row]:
    """The rows not stored yet, or stored with other numbers. `stored` is start -> (state, sum)."""
    def same(row: Row) -> bool:
        old = stored.get(row.start)
        return old is not None and abs(old[0] - row.state) < SAME and abs(old[1] - row.sum) < SAME
    return [row for row in rows if not same(row)]
