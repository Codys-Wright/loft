"""Files that hold what the user chose or built up. Readers take a broken one
for an empty one; whoever then writes it calls keep_broken first, so that what
was in it stays recoverable. (The shell's side: src/services/StateFile.qml.)
"""

from __future__ import annotations

import json
import shutil
import sys
from pathlib import Path


def keep_broken(path: Path) -> Path | None:
    """Copy `path` to `<path>.broken` (`.broken.2`, …) when it has content that
    isn't a JSON object. Raises OSError when it can't be read or copied: the
    caller must not replace it then."""
    path = Path(path)
    try:
        raw = path.read_bytes()
    except FileNotFoundError:
        return None
    if not raw.strip():
        return None
    try:
        if isinstance(json.loads(raw), dict):
            return None
    except ValueError:
        pass
    n, kept = 2, path.with_name(f"{path.name}.broken")
    while kept.exists():
        kept, n = path.with_name(f"{path.name}.broken.{n}"), n + 1
    shutil.copy2(path, kept)
    print(f"loft: {path} was broken; kept as {kept}", file=sys.stderr)
    return kept
