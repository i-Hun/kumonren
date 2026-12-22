# Roadmap

A stage ends when its acceptance runs in CI or was shown to the owner. Only the current stage is described in detail. A stage closes with a clean-up of unused decisions; where we must be ahead of others and how it is tested is in [ADR-0047](adr/0047-where-we-must-be-better.md).

## 1. Skeleton (current)

- [x] One repository, code rules in CI, short documents
- [x] Sample slice: a message is stored exactly once
- [x] Hub in Compose on plain Docker
- [ ] Check of `pog` under failure and a decision on the job queue ([ADR-0044](adr/0044-gleam-core-elixir-packages.md))
- [x] Engine as a second container; a model answer through a port
- [x] Comparison of two reports from end to end: a [scenario](../test/scenarios/compare_reports/run.py) in CI and an [accepted run](acceptance/0.1.0/README.md) on a real model
- [x] Helm chart of the hub and the same smoke test in `kind`; the engine joins it with its container

**Acceptance:** one command starts the hub and the engine on Docker and in `kind`. A message gets a model answer. Killing the engine in the middle gives one answer and one recorded cost.

**Queue check.** One transaction reserves money, writes an event and enqueues a job, and the node dies in the middle. Our own table and Oban go through the same failures: typed errors, timeouts, retries and unique jobs. The owner picks one.

## 2. Harness

Agent loop, sandbox, context management, Stop, budget, launcher for Docker and Kubernetes with a disk.

**Acceptance:** the agent solves a small task in the sandbox on both platforms. The disk survives a restart. A paid request is never counted as free.

## 3. Company

Sign-in through OIDC, several users, approvals, MCP Hub, Skill Hub.

**Acceptance:** a second user cannot see or call what belongs to the first. One approval gives exactly one action.

## 4. Boards

The private board of an agent, the team board, a lead agent with workers.

**Acceptance:** a lead agent splits a task between two workers, whose rights are not wider than those of the person who asked. A person accepts the result.

## 5. Pilot

Memory, Mattermost, backup with a tested restore, about ten people.

## Later

Standby hub, offline delivery, heavy compute jobs, knowledge layer, experiment log.
