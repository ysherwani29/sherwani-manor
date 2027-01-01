"""The presence engine, the push module (apns.py) and the energy costs (cost.py) have no Home Assistant imports: load them
straight from their integrations' folders. The integration tests (test_integration.py,
test_push_integration.py, test_energy_integration.py) find custom_components/ beside this folder."""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "custom_components" / "hearthside_presence"))
sys.path.insert(0, str(ROOT / "custom_components" / "hearthside_push"))
sys.path.insert(0, str(ROOT / "custom_components" / "hearthside_energy"))

try:
    # pytest-homeassistant-custom-component imports its own custom_components package first: add ours.
    import custom_components

    if isinstance(custom_components.__path__, list):
        custom_components.__path__.insert(0, str(ROOT / "custom_components"))
except ImportError:
    pass
