import sys
from pathlib import Path

# science_planner/ modules import each other by plain name, as when run as scripts.
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "science_planner"))
