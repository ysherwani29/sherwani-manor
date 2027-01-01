"""Who unlocked the front door, and how (door.py). No Home Assistant needed."""
from datetime import datetime, timedelta, timezone

from door import CODE, FINGERPRINT, Unlocks, icon_action, read_unlock

ICONS = "https://d33mytkkohwnk6.cloudfront.net/app/ActivityFeedIcons/"
# A person with a photo in the Yale app: the sensor's picture is the photo, not the action's icon.
PHOTO = "https://d3osa7xy9vsc0q.cloudfront.net/app/UserPhotos/42cfdfef-4019-4667-850d-0ca19aad15d7.webp"
NOW = datetime(2026, 12, 14, 18, 0, tzinfo=timezone.utc)


def test_the_yale_action_says_how():
    assert read_unlock("finger_unlock") == (True, FINGERPRINT)
    assert read_unlock("pin_unlock") == (True, CODE)
    assert read_unlock("pin_unlatch") == (True, CODE)


def test_locking_from_the_keypad_is_not_an_unlock():
    for action in ("finger_lock", "pin_lock", "onetouchlock", "one_touch_lock"):
        assert read_unlock(action) == (False, None)


def test_without_the_action_the_icon_says_how():
    assert icon_action(ICONS + "finger_unlock@3x.png") == "finger_unlock"
    assert read_unlock(None, ICONS + "finger_unlock@3x.png") == (True, FINGERPRINT)
    assert read_unlock(None, ICONS + "pin_unlock@3x.png") == (True, CODE)
    assert read_unlock(None, ICONS + "one_touch_lock@3x.png") == (False, None)


def test_a_photo_is_an_unlock_of_no_known_kind():
    assert icon_action(PHOTO) is None
    assert read_unlock(None, PHOTO) == (True, None)
    assert read_unlock(None, None) == (True, None)


def test_the_action_wins_over_a_photo():
    assert read_unlock("finger_unlock", PHOTO) == (True, FINGERPRINT)


def test_each_unlock_is_told_once():
    told = Unlocks()
    assert told.is_new("Morgan Hale", NOW, NOW, "a1")
    # The sensor flips back to the same activity a few seconds later.
    assert not told.is_new("Morgan Hale", NOW, NOW + timedelta(seconds=4), "a1")
    assert not told.is_new("Morgan Hale", NOW + timedelta(seconds=4), NOW + timedelta(seconds=4))
    # Someone else straight after is news.
    assert told.is_new("Robin Hale", NOW + timedelta(seconds=10), NOW + timedelta(seconds=10))
    # And Morgan again later on.
    later = NOW + timedelta(minutes=30)
    assert told.is_new("Morgan Hale", later, later, "a2")


def test_an_old_unlock_is_not_news():
    told = Unlocks()
    assert not told.is_new("Morgan Hale", NOW - timedelta(minutes=6), NOW, "a1")
    assert told.is_new("Morgan Hale", NOW - timedelta(minutes=1), NOW, "a2")
