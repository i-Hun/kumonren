# ADR-0025: Terminal file boundary inside the agent pod

Status: accepted (20 December 2026). Closes review B05. Post-probe amendment to `5d6d9df`: personal
pods only; §6 disables team/service shells.

## Context
Shared files, planted links and loopback let `terminal` attack `agent`
([ADR-0008](0008-code-sandbox.md)).

## Decision
- `KUMOREN_HOME` is mounted only in `agent`; `config.yaml` is rendered read-only each wake.
- Code comes only from the engine image; `/work` is data; skills never execute.
- Only `/run/kumoren-exec/exec.sock` crosses; credentials stay in `agent`.
- Failed checks give `restore_rejected`.
- Rules: [chapter 6](../spec/06-hermes-lifecycle.md).

## Consequences
- Profile changes apply at the next wake; `kumoren-exec` must be fuzzed.
