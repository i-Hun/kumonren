# ADR-0025: Terminal file boundary inside the agent pod

Status: accepted 2026-12-20. Closes review B05. The sandbox is now a container of its own, without the engine: [ADR-0045](0045-openshell-sandbox.md) and [ADR-0046](0046-kubernetes-sandbox-pod-per-agent.md) replace the socket, [ADR-0041](0041-launcher-and-volumes.md) replaces `KUMONREN_HOME`.

## Context
Shared files, planted links and loopback let `terminal` attack `agent` ([ADR-0008](0008-code-sandbox.md)).

## Decision
- Personal pods only; §6 disables team/service shells.
- `KUMONREN_HOME` mounted only in `agent`; `config.yaml` rendered read-only each wake.
- Code comes only from the engine image; `/sandbox` is data; skills never execute.
- Only `/run/kumonren-exec/exec.sock` crosses; credentials stay in `agent`.
- Failed checks give `restore_rejected`.
- Rules: [§6](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/06-hermes-lifecycle.md).

## Consequences
- Profile changes apply at the next wake; `kumonren-exec` must be fuzzed.
