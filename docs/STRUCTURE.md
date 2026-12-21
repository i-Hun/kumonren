# Project structure

Canon of directory and module names; add a missing name here, with a reason, in that change. Sources: [ADR-0037](adr/0037-repository-boundaries.md),
[§18.3](spec/18-repositories.md#183-recommended-split), [ADR-0038](adr/0038-module-contracts.md),
[ADR-0002](adr/0002-language-gleam-on-beam.md).

## 1. Naming rules

- Name what a part does (`sessions`, `usage`), not when built (`i2`, `slice1`, `v0_2`).
- `kebab-case`: directories, Markdown; `snake_case`: Gleam modules, Erlang/Elixir files.
- One codebase per repository: extend modules, never copy into new directories.
- Gleam; Hex packages first (`pog`, `wisp`, `mist`, `gleam_otp`, `gleam_erlang`,
  `gleam_json`, `gleam_crypto`, `gleam_time`, `envoy`). `*_ffi.erl` only without a package,
  beside its adapter, with a why-comment. Elixir only in `bridge/` (§18.3.2).

## 2. Three kinds of names — do not mix them

- **Code structure** (owner context; directories, modules, tests): `sessions`, `usage`, `approvals`, `memory`.
- **Milestone** (version; roadmap, Kanban, GitHub, `docs/acceptance/<version>/`): `0.1.0` … `0.6.0`, `1.0.0`.
- **Gate** (permission to proceed; `release/<version>/gates.yaml`): `text-acceptance`, `real-data`.

Milestones are never code names; they extend existing contexts. Tests are named by
behaviour (`test/kumoren_hub/sessions/stop_test.gleam`).

### Milestones (delivery order of §16.2.1)

- `0.1.0` (I1): one user, agent, read tool; cited comparison, private draft, audit.
- `0.2.0` (I2): interrupted turns, SSE cursor, Stop, Engine kill, leader change, one settlement.
- `0.3.0` (I3): second user, revocation, restore without leaks.
- `0.4.0` (I4): approvals, one outbound send, no duplicates.
- `0.5.0` (I5): concurrent agents, schedules, Planner, Workspace, Team board.
- `0.6.0` (I6): other v1 journeys, Knowledge Layer, install, rollback; `1.0.0` after G1.

Gates ([§16.2](spec/16-acceptance-and-release.md)): `text-acceptance` (G0), `release-candidate`
(G1), `real-data` (G2), `pilot-cutover` (G3), `expansion` (G4), `general-availability` (G5).

No testing in production: synthetic data, disposable environments; pilot starts with a no-outbound
rehearsal on a copy (§15); real data needs `real-data`.

## 3. `kumoren` — documentation and distribution (this repository)

```
kumoren/
    AGENTS.md  README.md
    compatibility.yaml        pins per release (§18.8.3)
    charts/kumoren/
    compose/                  single-host bundle (§12)
    checks/                   preflight/postflight CLI (logic in hub)
    docs/
        spec/                 chapters, probes, mockups, diagrams
        adr/
        acceptance/<version>/  gates/<gate>/   milestone and gate evidence
        STRUCTURE.md  ENGINEERING.md  SCHEMA.md  STACK.md  DESIGN.md  architecture.*
    release/<version>/        gates.yaml, notes
    scripts/                  spec lint, acceptance scorers
    prototypes/               throwaway evidence (§7)
```

## 4. `kumoren-hub` — control plane (Gleam/OTP)

Package `kumoren_hub`; one directory per ADR-0038 owner context: `api.gleam` (sole public
module), internals, `adapters/`. Never import other contexts' internals; SQL touches own tables only.

```
kumoren-hub/
    gleam.toml  manifest.toml
    contracts/     OpenAPI (/api/v1), Runtime API (/v1), Gateway API (/internal/v1),
                   JSON Schemas: job (kumoren.dev/job/v1), skill manifest
    migrations/    append-only SQL, one owner context per file
    bridge/        thin Elixir: Ecto.Multi, Postgrex, Oban OSS workers
    src/kumoren_hub.gleam   composition root
    src/kumoren_hub/
        identity/    principals, memberships, grants, OIDC
        approvals/   requests, decisions, `once`
        sessions/    leases, epochs, turns, checkpoints, cancel
        streams/     SSE cursor, reconnect, replay
        usage/       budgets, reservations, settlements, holds
        models/      routes, receipts, streams
        compute/     jobs, executors, output manifests (ADR-0013)
        schedules/   triggers, occurrences
        planner/     private cards, dependencies, admission
        board/       shared tasks, assignments
        workspace/   project links, handoffs
        delegation/  Exchange
        memory/      namespaces, provenance, revocation, MemoryPort (ADR-0020)
        knowledge/   sources, index, citations
        registry/    agents, skills, MCP servers, signatures
        gateway/     Gateway API, policy proxy
        snapshots/   workspace snapshots, restore, S3 (ADR-0028)
        audit/       immutable receipts
        operations/  health, postflight, drills
        http/        Wisp/Mist routers only
        platform/    ids, clock, codecs, config
    test/
        kumoren_hub/<context>/  unit/contract tests, fake/real adapters
        architecture/           import graph, export allowlist, table ownership
        scenarios/<journey>/    chapter 2 journeys: compare_reports, stop_turn
```

## 5. Other repositories

```
kumoren-runtime/          Kumoren Engine, Gleam/OTP (§18.3.4)
    src/kumoren_runtime.gleam
    src/kumoren_runtime/
        loop/             model calls, tool proposals, Stop
        context/          working context
        tools/            tool calls via MCP gateway
        workspace/        files, terminal (ADR-0025), snapshots
        hub_client/       Runtime API /v1 client
        platform/
    images/agent/  images/terminal/  test/

kumoren-ui/               Vue 3 + Nuxt (ssr: false) + Pinia + Nuxt UI, TypeScript (§18.3.3)
    app/pages/  app/components/  app/stores/  app/composables/
    api/                  openapi-typescript client
    tests/unit/  tests/acceptance/

kumoren-mcp/              gateway integration, not MCP servers (§18.3.5)
    agentgateway/         config, policies
    policy_proxy/         Gleam: usage reserve/settle
    transport/            isolated LiteLLM build
    conformance/          stub hub, Gateway API R and R−1

kumoren-skills/           tooling, not a service (§18.4)
    src/kumoren_skills/   lint, pack, sign, publish
    packages/             non-executable skill data
    evals/                eval harness
```

## 6. Order of filling

[§18.12](spec/18-repositories.md#1812-repository-bootstrap-order): `kumoren`; `kumoren-hub`
(`contracts/` first merge); `kumoren-runtime`, `kumoren-ui`; `kumoren-mcp`; `kumoren-skills`.

## 7. Prototypes

`prototypes/hub-0.1/`, `prototypes/hub-0.2/`, `prototypes/delegation-handoff/`: milestone evidence,
not extended; behaviour and tests move into `kumoren-hub` contexts, then directories are deleted.
