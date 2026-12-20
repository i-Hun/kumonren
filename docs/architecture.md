# Kumoren architecture

[Agent Planner, Schedules, Kumoren Workspace and Team board](spec/19-workspace.md)
answer different questions: one agent’s private queue, all authorized crons, parallel
project sessions and shared assignments respectively. Workspace opens through the Hub;
it is neither a filesystem nor a second scheduler. [Orca](https://orca.dev/) informs
session UX only; Multica informs the Team board only.

[ADR-0038](adr/0038-module-contracts.md) governs both planes. Each bounded context
owns its data. Organize changes by scenario (vertical slices), call only public typed
Gleam contracts or versioned events, and keep SDKs behind local ports where dependencies
vary. Never import another context’s implementation or query its tables. MemoryPort
uses Hindsight first; model and compute adapters are replaceable under the same tests.
No shared business layer, cyclic imports, per-module database or microservice requirement.

Status: design draft, December 2026. Nothing here is implemented yet.
The binding short version is the [specification](spec/README.md); reference
platforms are compared in [references.md](references.md).
Decisions are recorded in [`docs/adr/`](adr/README.md); the diagram is
[`docs/architecture.html`](architecture.html) (interactive; static copy below,
source `architecture.archify.json`).

![Kumoren modules and boundaries](architecture.svg)

Kumoren is an open-source platform that gives every employee of a company a
personal AI agent with memory, plus shared team agents, on the company's own
infrastructure. Its sole runtime is Kumoren Engine, built in Gleam on BEAM
OTP from v1. [Hermes Agent](https://github.com/NousResearch/hermes-agent)
is a historical functional reference, not a dependency. Kumoren is
fully open source (Apache-2.0, no enterprise edition): any company installs and
runs it without us, and every dependency is self-hostable and replaceable
([ADR-0021](adr/0021-fully-open-source.md)).

The design targets three goals, in this order:

1. **Scale on a cluster.** One install script puts the whole platform into an
   existing Kubernetes cluster and serves ~1,000 users. Every user has an agent
   with a place of its own, but agents sleep when idle: pods follow the agents
   that are awake, not the headcount. Heavy work runs on a separate compute
   plane with a queue and quotas.
2. **Run on one machine.** The same code and images run on a single host
   (`docker compose`) for trials, small teams and development.
3. **Be enterprise-grade by construction.** SSO, delegated access for agents,
   audit, metrics, traces and evals are part of the core, not add-ons.

Explicit interfaces isolate modules. Only optional modules can be switched
off; the control plane, Engine and enforcement boundaries are mandatory.

---

## 1. System elements

Follow a comparison of two Atlas runs. The browser names two reports; it cannot authorize a
read. The **Control Plane** (Hub and gateways) authenticates the caller, resolves immutable
references, checks both source policies and reserves cost. The **agent runtime** proposes a
comparison, never a grant. The **Compute Plane** runs queued heavy work against scoped inputs;
it cannot inherit the Hub's database or storage credentials. These are execution roles, not
trust zones. [§4](spec/04-planes-and-contracts.md) owns zones, wire formats and failure semantics.

A small comparison needs no compute job. Stream a private draft with citations. Sharing even a
summary is a new action: approve exactly its digest for a named audience, then authorize online.
The [build sequence](spec/16-acceptance-and-release.md#1621-build-order-compare-two-atlas-runs)
keeps this read-only until isolation, restart and cost accounting have evidence.

### 1.10 Personal and team environments

A team owns a record, not a shared login, shell or writable filesystem. Isolate invocations
across callers or destroy the pod. Only personal sessions can use a policy-enabled terminal;
it has no token. [§6](spec/06-hermes-lifecycle.md) owns sleep, process cleanup and snapshots.
[§19](spec/19-workspace.md) owns the four user scenarios; [§17](spec/17-web-ui.md) owns routes.

### 1.12 Guards on every turn

Use short transactions, not a lock across inference. Commit domain changes and Oban enqueue in
one transaction on the same Repo, connection and BEAM process (§4); crash between writes
rolls back both. Fence stale writers by epoch. A committed dispatch claim accepts an attempt, not
an effect. A paused sender can outlive a leadership change. Strict revocation therefore requires
receiver enforcement at effect commit or refusal. No external exactly-once guarantee. Separate
permission to check a receipt from permission to reveal it. Unknown billing keeps its maximum
reservation under [§10](spec/10-models-and-compute.md), even if the caller pressed Stop.

## 2. Modules and interfaces

Keep validation, use case and tests together. Use a local port for a varying dependency, not
for every function. A release boundary is not a reason to add a broker. [ADR-0038](adr/0038-module-contracts.md)
owns module boundaries; [§18](spec/18-repositories.md) owns release compatibility. Keep Gleam/OTP
for typed supervision and Oban OSS for durable jobs: mailboxes alone lose work on restart.
Vue/Nuxt/Pinia consumes the Hub contract; no second policy backend. [§3](spec/03-components.md)
owns provenance and the measurements needed before G1.

## 3. Two deployment modes from one code base

Kubernetes for company deployments; Compose for a constrained trial. Neither deployment mode
selects a delivery profile or waives authorization. Heavy compute uses a job contract, not a
long-running shell. No external runner fleet is needed for the first slice.

## 4. Install into somebody else's cluster

[§11](spec/11-company-infrastructure.md) owns infrastructure and egress; [§12](spec/12-installation.md)
owns preflight and postflight. Helm readiness does not admit users. Standard is mandatory;
offline adds local media and independent acceptance under [§16.3](spec/16-acceptance-and-release.md#163-independent-install-scenarios).

## 5. Scale: 1,000 users

Size awake pods, wake bursts and node loss separately. [§14](spec/14-performance-and-quality.md)
owns all numbers. Do not order from the worked example or from local probe throughput.

## 6. Hub ↔ Kumoren Engine boundary

The Engine requests scoped operations; the Hub owns checkpoints, grants and results. Resume
from a committed result by cursor, not by rerunning a tool. [Probe evidence](spec/upstream-boundaries.md)
distinguishes a trusted callback, a serial model turn and a transactional replay from production.

## 7. Access layer

### 7.2 What the agent may do on the human's behalf (delegation)

[§5](spec/05-identity-and-security.md) owns identity, approvals and schedule targets. An offline
grant is not a network exemption. [§7](spec/07-team-agents-and-tasks.md) narrows rights and
audience at each hop; the return path cannot widen either. A direct call does not change payer.

### 7.5 Policy engine: OPA vs Cedar vs own

Start with one typed Hub authorizer. Neither a second policy language nor a gateway cache can
establish current membership. [§9](spec/09-registry-skills-mcp.md) specifies tool enforcement.

## 8. Observability

### 8.1 Logs

Keep diagnostic logs separate from the security audit (§5) and billing ledger (§10). Correlate
by opaque identifiers, not prompts or credentials. Use bounded metric labels (§14).

## 11. Data, encryption, backup

Keep control and Oban schemas together; Hindsight has a separate database. Only scoped Hub
roles access object storage. Encryption does not confer read rights. [§13](spec/13-operations-and-recovery.md)
owns restore: independently commit restrictions before ACK, verify a current protected head,
quarantine every replay source even when the intent is absent, and refuse reopening without proof.
A backup bucket alone cannot establish freshness.

## 12. Upgrades

Pin a signed set, test N/N−1 and retain rollback artifacts (§18). Never roll back denial history
or re-enable an old sender merely because the previous binary starts. [§15](spec/15-pilot-and-rollout.md)
owns cutover and stop rules. §16 alone determines gate evidence.

## 16. Open questions

Measure streaming and recovery (§3.7), real adapter isolation, wake costs and the value of receipt
lookup versus safe manual reconciliation. These are experiments, not permission to bypass a gate.

## 18. Memory layer

[§8](spec/08-memory-and-knowledge.md) owns bank visibility, provenance, forget and publication.
Use Hindsight behind MemoryPort; no in-house engine. Keep a synthetic double for contract tests,
not as a production fallback. A provider callback cannot substitute for Hub checks. If freshness
or isolation is unprovable, withhold recall rather than consulting an older copy.
