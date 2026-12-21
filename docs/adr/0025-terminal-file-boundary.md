# ADR-0025: Terminal file boundary inside the agent pod

Status: accepted 2026-12-20. Closes review B05.

## Context
Shared files, planted links and loopback let `terminal` attack `agent` ([ADR-0008](0008-code-sandbox.md)).

## Decision
- Personal pods only; §6 disables team/service shells.
- `KUMOREN_HOME` mounted only in `agent`; `config.yaml` rendered read-only each wake.
- Code comes only from the engine image; `/work` is data; skills never execute.
- Only `/run/kumoren-exec/exec.sock` crosses; credentials stay in `agent`.
- Failed checks give `restore_rejected`.
- Rules: [§6](https://github.com/i-Hun/kumoren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/06-hermes-lifecycle.md).

## Consequences
- Profile changes apply at the next wake; `kumoren-exec` must be fuzzed.
