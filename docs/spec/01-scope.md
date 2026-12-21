# 1. Purpose, glossary and v1 boundaries

Surfaces: [§19.1](19-workspace.md#191-product-boundaries-and-provenance); modules: [ADR-0038](../adr/0038-module-contracts.md). Contradicting §1.5–1.7 is a defect.

## 1.1 What Kumoren is

Apache-2.0 platform: personal and team agents on company infrastructure; hub and Kumoren Engine are separate Gleam/OTP releases. ~1,000 employees on Kubernetes, or one machine ([ADR-0003](../adr/0003-two-deployment-modes.md)); self-run without vendors ([ADR-0021](../adr/0021-fully-open-source.md)); hub, agent pods (one sleeping pod per agent) and compute separate ([ADR-0001](../adr/0001-control-plane-and-runtime-boundary.md), [ADR-0013](../adr/0013-control-and-compute-planes.md)).

### 1.1.1 Three scenarios v1 must serve

| Scenario | "Works" in v1 means |
|---|---|
|Employee (any IdP member)|first sign-in creates a working personal agent; after choosing an allowed model, a first answer in web UI or Mattermost; memory across days; risky actions ask for approval; can export or delete everything they own|
|Team (team admin + one steward)|team agent with team credentials and budget, called from web UI or a Mattermost thread; knowledge shared only after steward approves a proposal; people and agent tasks on one board|
|Operator (platform admin)|one-command install with external checks before, in-cluster checks after; upgrade and rollback; backup and isolated restore drill; quotas and cost by person, team, model; audit trail an auditor can search|

### 1.1.2 Building blocks named in this chapter

[Chapter 3](03-components.md#32-full-provenance-table), [ADR-0035](../adr/0035-provenance-modes.md).

### 1.1.3 Pilot

Owner's ML team (~10), replacing its self-built agent hub; Mattermost ([§15](15-pilot-and-rollout.md)).

## 1.2 Principles (binding)

1. Apache-2.0, DCO, no paid tier, licence key or enterprise edition.
2. No mandatory closed or cloud service: every dependency has a self-hosted default and is replaceable; no telemetry; update checks off.
3. One engine, a pod per agent; the platform keeps full results separately under ACLs, immutable audit, budgets, approvals, durable checkpoints; no adapters, third-party hooks, plugins, forks, self-update ([ADR-0014](../adr/0014-agent-runtime-hermes-python.md)).
4. Hub `Authorizer` decides; model gateway, MCP gateway and memory validator enforce claims and mandatory live Hub decisions, never claims alone.
5. Durable waits checkpoint and release slots; inline completion without a checkpoint never queues a continuation (§10.14); outstanding liabilities stay reserved.
6. Revocation stops future actions incl. scheduled and continued ones ([§5](05-identity-and-security.md)).
7. No default model, silent fallback, automatic memory promotion or hidden widening in delegation.
8. Each component declares provenance mode, URL, licence.

## 1.3 Glossary

Terms are used exactly as defined here; new terms only via the integrator.

| Term | Definition |
|---|---|
|hub|Gleam/BEAM control plane (Wisp/Mist, SSE, `gleam_otp`, PostgreSQL, Oban OSS): identity, teams, sessions, scheduling, registry, task workspace, quotas, usage, audit, runtime rollout; one active replica + standby; `kumoren-ui` is a separate SPA|
|agent pod|pod (or host container set, single-node) of one agent; created on wake, stopped on sleep|
|`agent` / `terminal` container|`agent` runs the Engine, holds `KUMOREN_HOME` and turn token; `terminal` runs light shell for personal agents only, no token, shared data volume only, cannot write config or skills ([§6](06-hermes-lifecycle.md))|
|`kumoren-runtime`|Engine repo; `config.yaml` trusted, ro; skills are data; `state.db` disposable cache, not recovery state|
|compute plane|where jobs run, separate from agent pods|
|executor|hub-release module running jobs: `kubernetes` or `local` (rootless Podman); not a separate runner process in v1|
|job|heavy work per `kumoren.dev/job/v1`, queued in Oban, run by an executor|
|turn|input in, model and tool steps, events out; ends `final`, `error` or a checkpoint|
|turn token|per-turn (and per-hop) JWT ([§5.4.4](05-identity-and-security.md#544-authority-lifetimes)): agent subject, user actor, teams, tool scopes, model policy, banks, hub epoch|
|checkpoint|durable pause: `pending_approval`, `pending_job`, `pending_call`|
|wake / sleep|start pod and restore snapshot / stop after idle|
|snapshot|two archives, one manifest, a generation: `home` (eligible `KUMOREN_HOME`, no cache or trusted config; every turn end) and `work` (rest; sleep, explicit save)|
|restore view|only the hub accesses S3; it verifies the original and signs a filtered view bound to source manifest digest, generation, exclusions, output digests; ACLs rechecked on delivery, unknown denies; original never sent|
|bank|Hindsight bank: `u:` personal; `ta:` team-agent private, never readable by other users' agents; `t:` team governed, written only by the hub after steward approval; `o:` organisation learned; `o-pages` organisation governed|
|steward|the one approver of proposals into `t:` or organisation pages of a domain|
|proposal|draft shared memory with provenance awaiting a steward|
|approval card|single approval request in web and Mattermost: initiator, target, arguments, changes, deadline, scope|
|offline grant|explicit revocable permission to act while the user is absent|
|background start check|`IdpStatus` status-and-groups query before every background start, retry, continuation|
|delegation chain|synchronous call path (`chain_id`, `parent_call_id`, `call_id`); depth ≤ 2 edges from root 0|
|epoch|hub leadership generation, checked before every mutation|
|operation key|idempotency key of an external action; retries reuse it|
|`Authorizer`|`check(principal, action, resource, context)` behind every access decision|
|model endpoint|operator-registered OpenAI-compatible endpoint|
|model gateway|Gleam policy proxy before LiteLLM MIT core; mandatory in the company profile|
|MCP gateway|agentgateway, MCP data plane|
|vault|only home of tool credentials, inside the MCP hub|
|registry|hub tables of skills, MCP servers, tool/agent profiles, model policies, knowledge domains; immutable versions, labels|
|task workspace (board)|hub module for shared tasks, runs, reviews|
|preflight / postflight|external checks before install (IdP, DNS, endpoints, CA, S3, DB, quotas) / in-cluster after (bundled services, probe PVC, probe pod with RuntimeClass)|
|quota reservation / settlement|one root reservation with call and job sublimits (model, compute); unknown costs stay covered until evidence ([§10.7](10-models-and-compute.md#107-reservation-and-settlement))|

## 1.4 Owner decisions of 20 December 2026

Requirements, not open questions.

1. Gleam/OTP hub and Engine; Wisp/Mist, `gleam_otp`, Oban OSS via thin Elixir FFI, Ecto SQL/Postgrex ([ADR-0018](../adr/0018-hub-and-ui-elixir-liveview.md), [§3](03-components.md#37-backend-measurements-adr-0018)).
2. ML-team pilot on Mattermost ([§15](15-pilot-and-rollout.md)).
3. Company OIDC; Keycloak optional ([§12](12-installation.md)).
4. One reviewer per team-memory version (steward or §8.6.1 substitute); no second approver ([§8](08-memory-and-knowledge.md)).
5. `backup.retention` setting, no promised day count ([§13](13-operations-and-recovery.md)).
6. SCIM after v1; short sessions and background start check ([§5](05-identity-and-security.md)).
7. Operator-registered models; user picks an allowed model, may switch on request; no default or fallback ([§10](10-models-and-compute.md)).
8. Synchronous delegation to team/service agents only; rights = user ∩ narrowed parent ∩ target (rows, tools, memory, answer audience); depth ≤ 2; whole-chain audit; original caller pays ([§7](07-team-agents-and-tasks.md)).
9. Vue/Nuxt/Pinia `kumoren-ui` over `/api/v1` and SSE ([ADR-0036](../adr/0036-web-ui-vue-nuxt-pinia.md), [§17](17-web-ui.md)).

## 1.5 In v1

Every release passes **standard**; **offline** only when claimed (full disconnected bundle, IS-04) ([§16.3](16-acceptance-and-release.md)). Both deny egress by default; standard may use explicitly approved destinations, not implicit Internet access. An offline grant authorizes unattended work, not network access or a delivery profile. Hub ([4](04-planes-and-contracts.md)), identity and approvals ([5](05-identity-and-security.md)), Engine ([6](06-hermes-lifecycle.md)), Planner and Workspace ([19](19-workspace.md)), team agents, board, no team shell ([7](07-team-agents-and-tasks.md)), memory ([8](08-memory-and-knowledge.md)), registry ([9](09-registry-skills-mcp.md)), models and jobs ([10](10-models-and-compute.md)), install (Helm, `docker compose`) and operations ([12](12-installation.md), [13](13-operations-and-recovery.md)), observability ([14](14-performance-and-quality.md)).

## 1.6 Out of v1 (review §5 cuts)

- **Excluded:** second agent loop or external runtime adapter. **Not run, in v1 or later:** Nacos, Multica, Unity Catalog (ideas only). **Not run:** a second IdP for the pilot.
- **Out of v1, mention only as "later":** network runner, nested teams, GPU sessions, board customisation, snapshot dedup/lazy restore (also out of sizing), SCIM, Cedar, DCR, bundled analytics, multi-region, DB per team, multi-active hub, warm pools, per-user encryption, RFC 8693 token exchange, more messengers, semantic tool discovery, DLP routing, chargeback invoices, knowledge citation metrics and gap queue, RDF/OWL export, connectors beyond Markdown and git, `slurm`/`ssh` executors, Kueue, gVisor or Kata as a default (optional via `runtimeClassName`), all-in-one image, automatic memory promotion, second team-memory approver, asynchronous or background delegation, personal agents as delegation targets, stateless chat worker pool ([ADR-0019](../adr/0019-review-items-and-v1-guards.md), [ADR-0017](../adr/0017-task-workspace.md)).
- **Not cut:** background start check and offline-grant revocation; restore and restore drill; negative tests: denied foreign-bank reads, denied third delegation hop, denied cycles, approval invalidated by changed arguments, revoked user's schedule cancelled.

## 1.7 What Kumoren does not do

No hosting, model serving, general workflows, IDE, tracker replacement, injection immunity or revoking what was read.

## 1.8 Status of earlier records

Gleam backend ([ADR-0002](../adr/0002-language-gleam-on-beam.md), [Gleam probe](gleam-probe.md), [Oban probe](oban-probe.md)): parameterized SQL and `Oban.insert` share one same-process `Repo.transaction` in one database (`hub`, `oban`); Hindsight separate. ADR-0010, ADR-0012 and LiveView are historical; amendment notes in ADR-0004–0007, 0013–0014 are binding. Rejected platforms: [references.md](../references.md).

## 1.9 How to read this specification

Chapters 2–19; "must" binds, "should" is a default an operator may change with a recorded reason, "may" optional.

## 1.10 Acceptance

1. §1.3 terms mean the same in chapters 2–19; no other definition of bank prefixes, checkpoint or archive names.
2. No chapter requires a §1.6 item; each mention says "later" or "out of v1".
3. Each §1.4 decision has a requirement and acceptance test in its chapter.
4. No default model, no automatic memory promotion, one reviewer per version.
5. §1.6 negative tests are release criteria in [§16](16-acceptance-and-release.md).
6. No mandatory vendor service; every [§3](03-components.md) dependency has a self-hosted default.

## 1.11 Decision records

Used: ADR-0001, 0003, 0013, 0014, 0017, 0018, 0019, 0021, 0035, 0036.
