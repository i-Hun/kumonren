# Project structure

This file fixes every directory and module name in advance. New code fills a slot listed here; it
does not invent a new top-level name. A name that is missing here is added to this file in the
same change, with a reason. Sources: repository split [ADR-0037](adr/0037-repository-boundaries.md)
and [§18.3](spec/18-repositories.md#183-recommended-split), module ownership
[ADR-0038](adr/0038-module-contracts.md), language [ADR-0002](adr/0002-language-gleam-on-beam.md).

## 1. Naming rules

- Names say what a part of the product does (`sessions`, `usage`), never when it was built
  (`i2`, `slice1`, `v0_2`).
- Directories and Markdown files use `kebab-case`; Gleam modules and Erlang/Elixir files use
  `snake_case` (Gleam requires it).
- One codebase per repository. A new increment extends existing modules; it never copies a
  previous one into a new directory.
- Code is Gleam. Mature Hex packages come first (`pog`, `wisp`, `mist`, `gleam_otp`,
  `gleam_erlang`, `gleam_json`, `gleam_crypto`, `gleam_time`, `envoy`). A hand-written
  `*_ffi.erl` is allowed only where no package exists, lives next to the one adapter that needs
  it and starts with a comment saying why. Elixir is limited to `bridge/` (§18.3.2).

## 2. Three kinds of names — do not mix them

| Kind | What it names | Where it is used | Examples |
|---|---|---|---|
| Code structure | a meaningful part of the product (owner context) | directories, Gleam modules, tests | `sessions`, `usage`, `approvals`, `memory` |
| Milestone | a step of the delivery order, a version | roadmap, Kanban cards, GitHub milestones, `docs/acceptance/<version>/` | `0.1.0` … `0.6.0`, then `1.0.0` |
| Gate | a permission to do something next | `release/<version>/gates.yaml` | `text-acceptance`, `real-data` |

A milestone never becomes a directory or module name in code: it adds behaviour to existing
contexts. Tests are named after the behaviour they check (`test/kumoren_hub/sessions/stop_test.gleam`),
not after the milestone that introduced them.

### Milestones (delivery order of §16.2.1)

| Version | Spec row | Scope |
|---|---|---|
| `0.1.0` | I1 | one user, one agent, one read tool; cited comparison, private draft, audit |
| `0.2.0` | I2 | interrupted turns: SSE cursor, Stop, Engine kill, leader change, one settlement |
| `0.3.0` | I3 | second user, revocation, restore without leaks |
| `0.4.0` | I4 | approvals and one outbound send without duplicates |
| `0.5.0` | I5 | concurrent agents, schedules, Planner, Workspace, Team board |
| `0.6.0` | I6 | remaining v1 journeys, Knowledge Layer, install, rollback; then `1.0.0` after G1 |

Gates keep their names from [§16.2](spec/16-acceptance-and-release.md): `text-acceptance` (G0),
`release-candidate` (G1), `real-data` (G2), `pilot-cutover` (G3), `expansion` (G4),
`general-availability` (G5).

Nothing is tested in production. Every milestone runs on synthetic data and a disposable
environment; the pilot starts with a rehearsal on a copy without outbound actions (chapter 15),
and real data needs the `real-data` gate.

## 3. `kumoren` — documentation and distribution (this repository)

```
kumoren/
├── AGENTS.md                 rules for coding agents
├── README.md
├── compatibility.yaml        component pins per distribution release (§18.8.3)
├── charts/kumoren/           Helm chart
├── compose/                  single-host bundle (chapter 12)
├── checks/                   preflight/postflight CLI wrapper and catalogue (logic lives in the hub)
├── docs/
│   ├── spec/                 the specification (chapters 01–19, probes, mockups, diagrams)
│   ├── adr/                  decision records
│   ├── acceptance/<version>/ evidence per milestone (0.1.0, …); gates/<gate>/ for gate evidence
│   ├── STRUCTURE.md          this file
│   ├── ENGINEERING.md  SCHEMA.md  STACK.md  DESIGN.md  architecture.*
├── release/<version>/        gates.yaml and release notes
├── scripts/                  repository checks: spec lint, acceptance scorers
└── prototypes/               throwaway evidence code until `kumoren-hub` exists (§7)
```

## 4. `kumoren-hub` — control plane (Gleam/OTP)

Gleam package `kumoren_hub`. One directory per owner context of ADR-0038. Each context has an
`api.gleam` (its only public module), internal modules, and `adapters/` for replaceable
dependencies. Nothing imports another context's internals; SQL touches only own tables.

```
kumoren-hub/
├── gleam.toml  manifest.toml
├── contracts/                OpenAPI (/api/v1), Runtime API (/v1), Gateway API (/internal/v1),
│                             JSON Schemas: job (kumoren.dev/job/v1), skill manifest
├── migrations/               SQL, append-only, one owner context per file
├── bridge/                   thin Elixir: Ecto.Multi transaction, Postgrex, Oban OSS workers
├── src/kumoren_hub.gleam     composition root: wires contexts and adapters, starts the supervisor
├── src/kumoren_hub/
│   ├── identity/             principals, memberships, grants, OIDC sessions        (§5)
│   ├── approvals/            approval requests and decisions, `once` consumption    (§5, §9)
│   ├── sessions/             leases, epochs, turns, turn events, checkpoints, cancel (§4, §6)
│   ├── streams/              SSE delivery by cursor, reconnect, replay               (§4, §17)
│   ├── usage/                budgets, reservations, settlements, holds               (§10)
│   ├── models/               route selection, route receipts, model stream adapter   (§10)
│   ├── compute/              job submit/status/cancel, executors, output manifests   (§10, ADR-0013)
│   ├── schedules/            triggers and occurrences                                (§7)
│   ├── planner/              private cards, dependency graph, admission              (§19)
│   ├── board/                team board: shared tasks and assignments                (§7)
│   ├── workspace/            project links, session refs, handoff receipts           (§19)
│   ├── delegation/           Exchange between agents                                 (§7.4)
│   ├── memory/               namespaces, provenance, revocation, MemoryPort          (§8, ADR-0020)
│   ├── knowledge/            Knowledge Layer: sources, index, citations              (§8.12)
│   ├── registry/             agents, skills, MCP servers, labels, signatures         (§9)
│   ├── gateway/              Gateway API for agentgateway and the policy proxy       (§4.8, §9.9)
│   ├── snapshots/            workspace snapshots, restore views, S3                  (§13, ADR-0028)
│   ├── audit/                immutable receipts and evidence                         (§5, §13)
│   ├── operations/           health, postflight checks, backup/restore drills        (§13)
│   ├── http/                 Wisp/Mist routers for the three APIs; no business rules
│   └── platform/             mechanical primitives only: ids, clock, codecs, config
└── test/
    ├── kumoren_hub/<context>/   unit and contract tests per context (fake and real adapters)
    ├── architecture/            import-graph, export allowlist, table ownership (ADR-0038)
    └── scenarios/<journey>/     end-to-end journeys of chapter 2 (e.g. compare_reports, stop_turn)
```

## 5. Other repositories

```
kumoren-runtime/              Kumoren Engine, Gleam/OTP release (§18.3.4)
├── src/kumoren_runtime.gleam
├── src/kumoren_runtime/
│   ├── loop/                 turn loop: model calls, tool proposals, Stop
│   ├── context/              working context and strategy
│   ├── tools/                tool execution through the MCP gateway
│   ├── workspace/            files, terminal boundary (ADR-0025), snapshots to the hub
│   ├── hub_client/           Runtime API /v1 client generated from the pinned contracts
│   └── platform/
├── images/agent/  images/terminal/
└── test/

kumoren-ui/                   Vue 3 + Nuxt (ssr: false) + Pinia + Nuxt UI, TypeScript (§18.3.3)
├── app/pages/  app/components/  app/stores/  app/composables/
├── api/                      client generated by openapi-typescript from the pinned contracts
└── tests/unit/  tests/acceptance/    diff view, 500 rows, 5,000 log lines, SSE reconnect

kumoren-mcp/                  gateway integration, not MCP servers (§18.3.5)
├── agentgateway/             configuration templates and policies
├── policy_proxy/             Gleam policy proxy: usage reserve/settle
├── transport/                isolated LiteLLM transport build
└── conformance/              agentgateway versions against a stub hub, Gateway API R and R−1

kumoren-skills/               skill tooling, not a service (§18.4)
├── src/kumoren_skills/       lint, pack, sign, publish CLI
├── packages/                 non-executable skill data packages
└── evals/                    eval harness
```

## 6. Order of filling

Repositories follow [§18.12](spec/18-repositories.md#1812-repository-bootstrap-order): `kumoren`,
then `kumoren-hub` with `contracts/` as the first merge, then `kumoren-runtime` and `kumoren-ui`,
then `kumoren-mcp`, then `kumoren-skills`. Milestones follow §2 of this file. Each milestone adds
code and tests to existing contexts and journeys; its evidence goes to `docs/acceptance/<version>/`.

## 7. Prototypes

`prototypes/hub-0.1/`, `prototypes/hub-0.2/` and `prototypes/delegation-handoff/` are evidence
for accepted milestones, written before this structure existed. They are not extended. Their
behaviour and tests move into `kumoren-hub` contexts on Hex packages; the directories are then
deleted.
