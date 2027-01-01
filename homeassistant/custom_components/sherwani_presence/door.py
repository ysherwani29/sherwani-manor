"""Who unlocked the front door from outside, and how: with a fingerprint or a code.

Like engine.py this has no Home Assistant imports, so its tests run anywhere.

Home Assistant's Yale integration (`august`) gives both a fingerprint and a code as method "keypad" on
the lock's operator sensor. What tells them apart is the Yale activity's action ("finger_unlock",
"pin_unlock"), which Home Assistant keeps but does not show. The integration (__init__.py) reads it
from the Yale integration when it can. When it can't, the operator sensor's picture is the next best
thing: it is Yale's icon for the action (".../ActivityFeedIcons/finger_unlock@3x.png"), unless the
person has a photo in the Yale app, which then takes its place and says nothing of how.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime, timedelta
from typing import Optional

FINGERPRINT = "fingerprint"
CODE = "code"

# How old an unlock can be and still be told: the Yale cloud can be slow, but an unlock it only
# reports after a restart or an outage is history, not news.
FRESH_FOR = timedelta(minutes=5)
# The operator sensor flips back and forth between the latest few activities when Yale's push and
# its activity list arrive out of order. The same name again within this is the same unlock.
SAME_UNLOCK_WITHIN = timedelta(minutes=2)


def icon_action(picture: Optional[str]) -> Optional[str]:
    """The action named by Yale's icon ("finger_unlock"), or None for a person's photo or no picture."""
    if not picture or "/ActivityFeedIcons/" not in picture:
        return None
    return picture.rsplit("/", 1)[-1].split("@", 1)[0].split(".", 1)[0] or None


def read_unlock(action: Optional[str], picture: Optional[str] = None) -> tuple[bool, Optional[str]]:
    """Whether a keypad activity unlocked the door, and with what (FINGERPRINT, CODE or None for not
    known). `action` is the Yale activity's own; without it the picture's icon is read."""
    name = (action or icon_action(picture) or "").lower()
    if not name:
        return True, None  # a person's photo: the keypad is mostly used to come in
    if "lock" in name and "unlock" not in name:
        return False, None  # finger_lock, pin_lock, onetouchlock
    if "finger" in name:
        return True, FINGERPRINT
    if "pin" in name or "keypad" in name:
        return True, CODE
    return True, None


@dataclass
class Unlocks:
    """Remembers the unlocks already told, so each is told once."""

    told_ids: set = field(default_factory=set)
    told_names: dict = field(default_factory=dict)  # name -> when it was told

    def is_new(self, name: str, at: datetime, now: datetime, activity_id: Optional[str] = None) -> bool:
        """Whether an unlock by `name` at `at` is news, remembering it if so."""
        if now - at > FRESH_FOR:
            return False
        if activity_id and activity_id in self.told_ids:
            return False
        last = self.told_names.get(name)
        if last is not None and abs(at - last) < SAME_UNLOCK_WITHIN:
            return False
        if activity_id:
            self.told_ids.add(activity_id)
        self.told_names[name] = at
        self.told_names = {n: t for n, t in self.told_names.items() if now - t < SAME_UNLOCK_WITHIN}
        if len(self.told_ids) > 200:
            self.told_ids = {activity_id} if activity_id else set()
        return True
