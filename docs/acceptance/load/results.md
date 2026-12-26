# Load results, 24 December 2026

**These numbers are not the capacity of the platform.** Every run shared its computer with other work, so they show which defects the load found and that the fixes hold. The sizing of the hub, the engine and PostgreSQL waits for a run on a free computer.

Runs of `python3 test/scenarios/load/run.py` with the limits of [profile.md](profile.md). Fixes: pull request #282.

## The computer

AMD Ryzen 7 5800H, 8 cores and 16 threads, 58 GiB, NVMe disk, Linux 7.0, Docker. In the run "after" other work took 8 of the 16 processors at the median of the steady phase, tasks waited for a processor 49 % of the time, and the load average reached 84. In the run "before" it reached 67; the other values were not recorded yet.

## Before and after

The two columns are **not the same scenario**. "Before" is `main` of the morning with the first version: three model requests for a personal turn, four readers of a team turn, pages polled every 5 s, 4 steady minutes. "After" has six model requests, an MCP tool, memory, live streams for people, two readers of a team turn and 10 steady minutes. The runner itself was late in "before" (0.3 s at p95).

The scenario changed again after "after": eight readers of each team turn instead of two, stricter rules for answers, histories and held money, and the web app and its JSON requests instead of server-rendered pages. See [the current page measurement](profile.md). The full `company` profile has not run since, so no number here is of the scenario in this directory.

| | Before | After | Limit |
|---|---|---|---|
| Failed turns | 1,471 of 2,007 that ended | 0 of 8,116 | 0 |
| Failed requests | 10,051 of 23,047 | 0 of 37,678 | 0.1 % |
| Page, p95 / p99, refused ones too | 1.9 / 2.6 s | 0.19 / 0.49 s | 0.3 / 1 s |
| Message, p95 / p99, refused ones too | 1.2 / 1.5 s | 0.20 / 0.27 s | 0.3 / 1 s |
| Wait for an engine, p95 / p99 | 0.42 / 0.61 s | 0.73 / 0.87 s | 2 / 5 s |
| Event to its reader, p95 / p99 | 2.7 / 4.0 s | 0.53 / 0.61 s | 1 / 2 s |
| **Turn beyond its script, p95 / p99** | 55 / 60 s | **6.4** / 8.8 s | 5 / 10 s |
| **Recovery after the burst** | never: 1,810 turns still open after ten minutes | **324 s** until nothing waited | 300 s |

**Two limits are missed**, in bold. Two other full runs, on a busier computer, also missed the limits of pages and messages (page p95 0.45 and 0.56 s). Whether the platform or the computer misses them is open until a run on a free one.

In the run "after" each message had one turn and one answer, each of 32,045 model requests had one charge, and nobody saw anything of another person. One rule was broken and the judge of that day excused it: a request of a turn that a person stopped was reserved, never sent, and its money stayed held. #282 returns it at once now, and the judge excuses it no more.

## What broke first, and what was done

1. Each model request summed the history of its shares under the lock of the one budget row. Totals are kept now.
2. The claim query compared each waiting turn with each running one. Now it stops at the first free turn.
3. The hub had 10 database connections and refused after 50 ms of waiting; idle engines and each open stream asked all the time. Now 20 connections, one question for all streams, one idle worker of an engine.
4. A single `503` of the busy hub ended a turn. It is repeated now.
5. A waiting stream took 248 KB in a test of 500 streams, now 44 KB.
6. The budget row was held for about ten statements and a flush of the disk. Now for one statement.
7. A sandbox stayed blocked when the hub had not answered the launcher. The launcher withdraws now.
8. A turn of the scenario of the run "after" cost 942 statements, now 622.

## The next bottleneck

Probably the processor time of PostgreSQL. `pgo`, the driver, sends each statement without a name, so PostgreSQL parses and plans it again; for the two most frequent ones that takes more than twice as long as to run them. To be confirmed on a free computer.

## Again

`--wait-quiet 60` waits for a free computer, the report says how busy it was, and a verdict "on a busy computer" is no capacity. On a shared computer put the containers into a cgroup with a limit (`LOAD_COMPOSE_EXTRA`, `cgroup_parent`). One run at a time; it removes its containers at the end. `--profile short` checks only the rules of correctness.
