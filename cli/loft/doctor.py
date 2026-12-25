"""`loft doctor perf`: is the shell keeping up, and if not, why.

Asks the running shell (`quickshell ipc … call perf status`, src/services/
Perf.qml) for its own numbers: CPU % and RSS, main-thread (event loop) lag
p50 / p99 / max over the last 30 s, video wallpapers loaded / playing and how
they decode, child processes, reloads. Then adds what the
shell can't see itself: its child processes by name (duplicates after a
reload, zombies) and, from the journal, whether Qt has been copying video
frames back to the CPU ("vaExportSurfaceHandle failed": the VAAPI zero-copy
path isn't working).

Exit status: 0 = fine, 1 = trouble (see the verdict lines), 2 = no shell.
"""

from __future__ import annotations

import json
import re
import subprocess
import time
from collections import Counter
from pathlib import Path

STALLS = """`loft doctor stalls`: what the shell waits for when it stalls.

Watches the shell's main thread from outside for a while, through /proc, and
changes nothing. The thread is idle while it sleeps in poll(); any longer time
away from there is a stall, and the kernel says what it was doing: computing,
waiting for a CPU core, or asleep in some kernel function (named): waiting for
another thread, the graphics driver, or memory. A wait for an answer that is
itself a poll() looks idle and is missed.

Exit status: 0 = no stall, 1 = stalls, 2 = no shell or not allowed to look.
"""


def _ipc(shell_path: str, pid: int | None, target: str, fn: str) -> dict | None:
    sel = ["--pid", str(pid)] if pid else ["--any-display", "--path", shell_path]
    try:
        r = subprocess.run(["quickshell", "ipc", *sel, "call", target, fn], capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        return None
    if r.returncode != 0:
        return None
    try:
        return json.loads(r.stdout)
    except json.JSONDecodeError:
        return None


def _name(argv: list[str]) -> str:
    """A short label: the program and its first two real arguments
    (interpreter flags dropped, paths shortened to their last part)."""
    words = [Path(argv[0]).name.removeprefix(".").removesuffix("-wrapped")]
    for a in argv[1:]:
        if a.startswith("-") or "\n" in a or "," in a or len(a) > 60:
            continue  # flags, inline scripts, event lists
        words.append(Path(a).name if "/" in a else a)
        if len(words) == 4:
            break
    return " ".join(words)


def children(pid: int) -> list[dict]:
    out = []
    try:
        kids = Path(f"/proc/{pid}/task/{pid}/children").read_text().split()
    except OSError:
        return out
    for k in kids:
        try:
            stat = Path(f"/proc/{k}/stat").read_text()
            state = stat[stat.rindex(")") + 2]
            cmd = Path(f"/proc/{k}/cmdline").read_bytes().split(b"\0")
            argv = [c.decode(errors="replace") for c in cmd if c]
            name = _name(argv) if argv else stat[stat.index("(") + 1 : stat.rindex(")")].lstrip(".")
        except (OSError, ValueError):
            continue
        out.append({"pid": int(k), "state": state, "name": name, "argv": argv})
    return out


def journal_copyback(pid: int) -> int:
    """How many "vaExportSurfaceHandle failed" lines this shell process logged."""
    try:
        r = subprocess.run(
            ["journalctl", "--user", f"_PID={pid}", "--no-pager", "-o", "cat", "-g", "vaExportSurfaceHandle failed"],
            capture_output=True, text=True, timeout=10,
        )
    except (OSError, subprocess.TimeoutExpired):
        return -1
    return len([line for line in r.stdout.splitlines() if "vaExportSurfaceHandle" in line])


def verdicts(s: dict, kids: list[dict], copyback: int) -> list[str]:
    bad = []
    lag = s.get("lag", {})
    if lag.get("p99", 0) > 50:
        bad.append(f"main thread lag p99 {lag['p99']} ms (> 50 ms): the shell stutters")
    if s.get("cpu", 0) > 60:
        bad.append(f"shell CPU {s['cpu']}% (> 60%)")
    v = s.get("videos", {})
    if copyback > 0 and v.get("playing", 0) > 0:
        bad.append(
            f"video frames are copied back to the CPU ({copyback} 'vaExportSurfaceHandle failed' in the journal): "
            "QtMultimedia without Loft's zero-copy fix, or QT_FFMPEG_DECODING_HW_DEVICE_TYPES overridden"
        )
    # The same long-running helper twice (same command line): one is left
    # over. One-shot commands (sh -c …, a quick `loft …`) come and go.
    same = Counter("\0".join(k["argv"]) for k in kids if k["state"] != "Z" and k["argv"] and Path(k["argv"][0]).name not in ("sh", "bash"))
    dups = [f"{_name(a.split(chr(0)))} ×{c}" for a, c in same.items() if c > 1]
    if dups:
        bad.append("duplicate helper processes (left over from a reload?): " + ", ".join(dups))
    zombies = [k for k in kids if k["state"] == "Z"]
    if len(zombies) > 3:
        bad.append(f"{len(zombies)} zombie children")
    return bad


def cmd_perf(ctx, a) -> None:
    pid = a.pid
    s = _ipc(str(ctx.shell_path), pid, "perf", "status")
    if s is None:
        print("loft doctor perf: no running shell answered (`quickshell ipc … call perf status`)")
        raise SystemExit(2)
    pid = pid or s.get("pid")
    kids = children(pid) if pid else []
    copyback = journal_copyback(pid) if pid else -1
    s["children"] = kids
    s["copyBack"] = copyback
    bad = verdicts(s, kids, copyback)
    s["trouble"] = bad
    if a.json:
        print(json.dumps(s, indent=1))
        raise SystemExit(1 if bad else 0)

    lag = s.get("lag", {})
    v = s.get("videos", {})
    print(f"shell        pid {pid}, up {s.get('uptime', 0) // 60} min, {s.get('reloads', 0)} reload(s)")
    print(f"cpu          {s.get('cpu', 0)}% now, {s.get('cpuAvg', 0)}% over {s.get('window', 30)} s · rss {s.get('rssMB', 0)} MB")
    print(f"main thread  lag p50 {lag.get('p50', 0)} ms · p99 {lag.get('p99', 0)} ms · max {lag.get('max', 0)} ms · stalls>50ms {lag.get('stalls', 0)}"
          + ("" if s.get("settled", True) else " · just (re)loaded: lag counts after 20 s"))
    print(f"videos       {v.get('playing', 0)} playing / {v.get('loaded', 0)} loaded · decode: {v.get('decode', '?')}"
          + (f" · held: {v['held']}" if v.get("held") else "")
          + (f" · copy-back seen {copyback}×" if copyback > 0 else ""))
    for p in v.get("players", []):
        state = "playing" if p.get("playing") else ("held: " + p["held"] if p.get("held") else "paused")
        print(f"               {p.get('screen', '?'):<10} {state:<26} {'display copy' if p.get('copy') else 'original':<13} {p.get('size', '')}  {p.get('path', '')}")
    print(f"children     {len(kids)}: " + ", ".join(f"{k['name']}{' (zombie)' if k['state'] == 'Z' else ''}" for k in kids))
    if "cpuWaitMs" in s:
        print(f"host         waiting for a CPU core {s['cpuWaitMs']} ms/s · pages read back from swap or disk {s.get('faultsPerS', 0)}/s")
    if s.get("hints"):
        print("shell says   " + "; ".join(s["hints"]))
    print()
    if bad:
        for b in bad:
            print(f"TROUBLE  {b}")
        raise SystemExit(1)
    print("OK")


# Where a sleeping thread is (/proc/…/wchan) → what that means.
_WAITS = [
    (r"futex", "another thread"),
    (r"(^|_)nv|os_acquire|drm|dma_fence|amdgpu|i915", "graphics driver"),
    (r"swap|folio|io_schedule|migration|filemap|page", "memory or disk"),
]


def _waits_for(wchan: str) -> str:
    what = next((label for pat, label in _WAITS if re.search(pat, wchan)), "")
    return f"waiting: {what} ({wchan})" if what else f"waiting in {wchan}"


def watch_stalls(pid: int, seconds: float, least_ms: float, found=None) -> list[dict]:
    """Stalls of the main thread of `pid`: [{at, ms, why: {what: ms}}], most of the time first."""
    d = Path(f"/proc/{pid}/task/{pid}")
    (d / "syscall").read_text()  # PermissionError: then wchan only ever says 0

    def sched() -> tuple[float, float]:
        run, wait = (d / "schedstat").read_text().split()[:2]
        return int(run) / 1e6, int(wait) / 1e6

    stalls: list[dict] = []
    end = time.monotonic() + seconds
    since, asleep, last = None, Counter(), time.monotonic()
    run0, wait0 = sched()
    while (now := time.monotonic()) < end:
        if now - last > 0.03:
            last = now  # it was us who got no time: count from here
        stat = (d / "stat").read_text()
        wchan = (d / "wchan").read_text().strip()
        sleeping = stat[stat.rindex(")") + 2] in "SD" and wchan not in ("", "0")
        if sleeping and "poll" in wchan:
            if since is not None and (ms := (now - since) * 1000) >= least_ms:
                run, wait = sched()
                why = asleep + Counter({"computing": run - run0, "waiting for a CPU core": wait - wait0})
                stall = {"at": time.strftime("%H:%M:%S"), "ms": round(ms), "why": {k: round(v) for k, v in why.most_common() if v >= 1}}
                stalls.append(stall)
                if found:
                    found(stall)
            since = None
            run0, wait0 = sched()
        else:
            if since is None:
                since, asleep = last, Counter()  # it left poll() some time after the last look
            if sleeping:
                asleep[_waits_for(wchan)] += (now - last) * 1000
        last = now
        time.sleep(0.005)
    return stalls


def cmd_stalls(ctx, a) -> None:
    pid = a.pid or (_ipc(str(ctx.shell_path), None, "perf", "status") or {}).get("pid")
    if not pid:
        print("loft doctor stalls: no running shell answered")
        raise SystemExit(2)

    def line(s: dict) -> None:
        print(f"{s['at']}  {s['ms']:>5} ms  " + ", ".join(f"{k} {v} ms" for k, v in s["why"].items()), flush=True)

    if not a.json:
        print(f"Watching the shell (pid {pid}) for {a.seconds:g} s: stalls of {a.least:g} ms and more. Use the desktop meanwhile.", flush=True)
    try:
        stalls = watch_stalls(pid, a.seconds, a.least, None if a.json else line)
    except OSError as e:
        print(f"loft doctor stalls: can't watch pid {pid}: {e.strerror}")
        raise SystemExit(2) from None
    total: Counter = Counter()
    for s in stalls:
        total.update(s["why"])
    if a.json:
        print(json.dumps({"pid": pid, "stalls": stalls, "total": dict(total.most_common())}, indent=1))
    elif stalls:
        print(f"\n{len(stalls)} stalls, the longest {max(s['ms'] for s in stalls)} ms. In all:")
        for k, v in total.most_common():
            print(f"  {v:>6} ms  {k}")
    else:
        print("No stall.")
    raise SystemExit(1 if stalls else 0)


def add_parser(top) -> None:
    doc = top.add_parser("doctor", help="checks: `loft doctor perf` (shell CPU, lag, video wallpapers, helpers), `stalls` (what it waits for)")
    sub = doc.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("perf", help="the running shell's CPU, memory, main-thread lag, videos and helper processes", description=__doc__)
    s.add_argument("--pid", type=int, help="the shell's pid (default: the shell for this display)")
    s.add_argument("--json", action="store_true")
    s.set_defaults(fn=cmd_perf)

    s = sub.add_parser("stalls", help="what the shell waits for when it stalls (watches it, changes nothing)", description=STALLS)
    s.add_argument("seconds", type=float, nargs="?", default=60, help="how long to watch (default: 60)")
    s.add_argument("--least", type=float, default=50, metavar="MS", help="the shortest stall to name (default: 50)")
    s.add_argument("--pid", type=int, help="the shell's pid (default: the shell for this display)")
    s.add_argument("--json", action="store_true")
    s.set_defaults(fn=cmd_stalls)
