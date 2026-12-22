#!/usr/bin/env python3
"""Parse every shell QML/JS file with qmllint; fail on syntax errors only.

    python3 tests/qml_syntax.py [--qmllint PATH] src lock

Run by `nix flake check` (qml-syntax). qmllint runs with --bare, so the result
does not depend on which Qt or Quickshell modules are installed: unresolved
imports, types and names are expected and ignored. What fails is a file that
does not parse, duplicated ids, and anything qmllint itself calls an error.
Semantic mistakes (a wrong property name) need the shell to be loaded.
"""

import argparse
import json
import subprocess
import sys
from pathlib import Path


def fatal(warning):
    # Parse errors are "syntax" / "syntax.*", at type "warning" (Qt 6.11).
    kind = warning.get("id", "")
    return kind.split(".")[0] == "syntax" or warning.get("type") in ("critical", "error", "fatal")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--qmllint", default="qmllint")
    ap.add_argument("paths", nargs="+", type=Path)
    args = ap.parse_args()

    files = []
    for path in args.paths:
        found = [path] if path.is_file() else sorted(p for p in path.rglob("*") if p.suffix in (".qml", ".js"))
        if not found:
            sys.exit(f"qml-syntax: no QML or JS files in {path}")
        files += [str(p) for p in found]

    # The exit status is no use: it is non-zero for unresolved types too.
    run = subprocess.run(
        [args.qmllint, "--ignore-settings", "--bare", "--json", "-", *files],
        capture_output=True, text=True,
    )
    try:
        results = json.loads(run.stdout)["files"]
    except (ValueError, KeyError):
        sys.exit(f"qml-syntax: qmllint gave no report (exit {run.returncode}):\n{run.stderr}")
    if len(results) != len(files):
        sys.exit(f"qml-syntax: qmllint reported {len(results)} of {len(files)} files")

    errors = 0
    for result in results:
        hits = [w for w in result["warnings"] if fatal(w)]
        for w in hits:
            print(f"{result['filename']}:{w.get('line', 0)}:{w.get('column', 0)}: {w['message']} [{w.get('id', '')}]")
        errors += len(hits)
    print(f"qml-syntax: {len(files)} files, {errors} errors")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
