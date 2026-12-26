"""What the computer itself does beside the run: how long its disk takes to flush, who waits
for its processors and its disk, and how much of its processors is taken by others.

The containers of the run and the runner are ours. All else counts as other work, also what
Docker and the kernel do for the run outside the cgroups of the containers."""

import os
import re
import statistics
import time
from pathlib import Path

OTHER = "other work on this computer, processors"
PRESSURE = {"waiting for a processor, %": "proc/pressure/cpu",
            "waiting for the disk, %": "proc/pressure/io"}
FIGURES = (OTHER, *PRESSURE)
# Above one of these a computer is busy with something else than the run.
MOST_OTHER = 1 / 4  # Of the processors, at the median of the steady phase.
SLOWEST_FLUSH_MS = 5
# Below this share for this long it is quiet enough to begin.
QUIET_OTHER = 1 / 8
QUIET_SECONDS = 60
READ_SECONDS = 5


def flush_ms(printed):
    """From pg_test_fsync, fdatasync with one write of 8 kB: what PostgreSQL does on Linux."""
    found = re.search(r"^\s*fdatasync\s.*?([\d.]+) usecs/op", printed, re.MULTILINE)
    return round(float(found[1]) / 1000, 3) if found else None


def text_of(path):
    """None where another kernel or system has no such file, or will not give it."""
    try:
        return path.read_text()
    except OSError:
        return None


def own_seconds():
    """The processor time of the runner and of the commands it has waited for."""
    return sum(os.times()[:4])


class Machine:
    """One reading after another: processor time is what was used since the one before."""

    def __init__(self, root=Path("/"), own=own_seconds, clock=time.monotonic):
        self.root, self.own, self.clock = root, own, clock
        self.cgroups = {}  # The cpu.stat of a container by its id.
        self.before = None

    def read(self, containers):
        """The figures that this computer has, and when they were read."""
        found = {"at": time.time()}
        for name, path in PRESSURE.items():
            if pressure := re.search(r"^some avg10=([\d.]+)",
                                     text_of(self.root / path) or "", re.MULTILINE):
                found[name] = float(pressure[1])
        now = (self.clock(), self.busy_seconds(), self.used_by(containers), self.own())
        before, self.before = self.before, now
        if before and None not in (before[1], before[2], now[1], now[2]):
            (began, busy, used, own), (ended, busy_now, used_now, own_now) = before, now
            # A container that is new has used all it says since the reading before.
            ours = own_now - own + sum(
                seconds - used.get(container, 0) for container, seconds in used_now.items())
            found[OTHER] = round(max(0, busy_now - busy - ours) / (ended - began), 2)
        return found

    def busy_seconds(self):
        """Of all processors since the start of the computer."""
        line = (text_of(self.root / "proc/stat") or "").partition("\n")[0].split()
        if line[:1] != ["cpu"]:
            return None
        # user, nice, system, idle, iowait, irq, softirq, steal. A guest is in user already.
        ticks = [int(value) for value in line[1:9]]
        return (sum(ticks) - sum(ticks[3:5])) / os.sysconf("SC_CLK_TCK")

    def used_by(self, containers):
        """Seconds by container, None if one of them cannot be found: its work would count
        as that of others."""
        used = {}
        for container in containers:
            seconds = self.cpu_seconds(self.cgroups.get(container))
            if seconds is None:  # Not looked for yet, or started again elsewhere.
                for at, _, files in os.walk(self.root / "sys/fs/cgroup"):
                    if container in Path(at).name and "cpu.stat" in files:
                        self.cgroups[container] = Path(at) / "cpu.stat"
                        seconds = self.cpu_seconds(self.cgroups[container])
                        if seconds is not None:
                            break
            if seconds is None:
                return None
            used[container] = seconds
        return used

    def cpu_seconds(self, path):
        found = path and re.search(r"^usage_usec (\d+)", text_of(path) or "", re.MULTILINE)
        return int(found[1]) / 1_000_000 if found else None


def by_phase(samples, phases):
    """Median and most of each figure in each phase. `phases` says when each one began."""
    values = {}
    for found in (sample["machine"] for sample in samples):
        begun = [name for name, began in phases.items() if began <= found["at"]]
        if not begun:
            continue
        phase = max(begun, key=phases.get)
        for name in FIGURES:
            if name in found:
                values.setdefault(phase, {}).setdefault(name, []).append(found[name])
    return {phase: {name: {"median": statistics.median(all_of), "max": max(all_of)}
                    for name, all_of in figures.items()}
            for phase, figures in values.items()}


def busy(phases, flushes, processors):
    """Whether the times of the steady phase are those of a computer busy with other things."""
    other = phases.get("steady", {}).get(OTHER, {}).get("median", 0)
    return (other > processors * MOST_OTHER
            or any(flush > SLOWEST_FLUSH_MS for flush in flushes if flush is not None))


def wait_quiet(limit, read, processors, clock=time.monotonic, sleep=time.sleep):
    """Waits at most `limit` seconds. Returns whether it became quiet, None if this computer
    cannot tell, and how long it waited."""
    began = last = clock()
    quiet = 0
    read()
    while (waited := clock() - began) < limit:
        sleep(min(READ_SECONDS, limit - waited))
        now, other = clock(), read().get(OTHER)
        if other is None:
            return None, now - began
        quiet = quiet + now - last if other < processors * QUIET_OTHER else 0
        last = now
        if quiet >= QUIET_SECONDS:
            return True, now - began
    return False, clock() - began
