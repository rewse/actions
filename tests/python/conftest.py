"""Makes the modules in dependabot-review/agent/ importable from the tests."""

import sys
from pathlib import Path

sys.path.insert(
    0, str(Path(__file__).resolve().parents[2] / "dependabot-review" / "agent")
)
