# ADR-0022: Background start check and revocation

> Post-probe amendment to `5d6d9df`: §13.6.6 replaces local-only acknowledgement. §4.14 distinguishes acceptance from effect.

Status: accepted (20 December 2026).

Closes review **B01**: revocation must stop background work, including service agents whose owner
has been revoked.

## Context

Kumoren agents work without a live user: schedules, retries of failed runs, continuations after a
compute job or a delegated call, and messenger wakes. An earlier design relied on short web sessions
and IdP group claims read at login. SCIM provisioning is after v1 (owner decision 6). Short sessions
stop a disabled person from using the browser. They do not stop the person's agent from running
scheduled work with offline grants issued last week. The review classed this as a blocker: a
disabled employee's agent could keep reading and writing company systems for days.

Service agents add a second case. They act for a team function, not for a person, but someone must
answer for them. When that person leaves, the agent must not run on rights nobody holds any more.

## Decision

1. **Short sessions.** Browser sessions refresh through OIDC every 15 minutes (setting), with an
   idle limit of 30 minutes and an absolute limit of 10 hours. Each refresh re-reads status and
   groups. A refresh token rejected by the IdP ends the session at once.
2. **`IdpStatus` adapter** (own, no reference). This is a typed Gleam interface with
   `status(iss, sub)`, returning active with groups, disabled, not found or error, and `health()`.
   v1 ships `oidc_refresh`, `keycloak_admin` and `http_webhook`. Results are cached for at most
   300 s (default 60 s), and the cache is dropped on any revocation event. Cached positives are advisory only.
   Require fresh evidence per §5 for each start, effect and protected delivery; derivative
   leases never outlive the underlying evidence. Test revocation just after cache fill.
3. **Background start check.** `BackgroundStart.check` runs before every background start, every
   retry and every continuation that runs without a live web session of the principal. It also runs
   before every delegated call started by a background run and every messenger wake outside a live
   session. Static checks forbid enqueuing background workers around it.
4. **Decisions.**
   - Active: the run starts, after applying any group change.
   - Disabled or not found: the run is cancelled and the principal is revoked (point 6).
   - Timeout or unavailable: the run is deferred with backoff up to `background.idpDeferMax`
     (default 6 h), then skipped, and the owner is notified. A deferral never becomes "assume
     active".
   - Misconfigured: background is disabled platform-wide and an alert fires.
5. **Checked at install.** The postflight calls `health()` and `status()` for a test principal. It
   also verifies that a disabled test user is detected. If no adapter is configured or the check
   fails, `background.enabled=false`: schedules, offline grants and background continuations cannot
   be created, while interactive work continues.
6. **Revocation sequence.** First fence and publish the restriction independently under §13.6.6.
   The local application is one epoch-checked transaction
   ([ADR-0026](0026-hub-leadership-sessions-epoch.md)). It marks the principal revoked and revokes
   all of its offline, session and managed grants. It marks tool connections revoked and deletes
   their refresh tokens after commit. It cancels queued, deferred and running background runs and
   open checkpoints, orphans service agents the principal owns, ends web sessions and access tokens,
   and writes audit events. After commit, heartbeats return `principal_revoked` and no mutation is
   authorized. Include affected foreground and background jobs: durably suppress delivery and
   enqueue stop for running attempts in the same transaction. Executor shutdown is asynchronous;
   retain settlement and reconciliation under [§10.14](../spec/10-models-and-compute.md#1014-job--checkpoint-join-b07).
   ACK only after §13.6.6 completion; committed claims remain in flight (§4.14).
7. **Humans and service agents are distinct principal types.** A service agent has exactly one
   human owner who is a member of its team. Its rights are capped by the owner's current rights. If
   the owner is revoked or leaves the team, the agent becomes `orphaned`, its runtime state becomes
   `suspended`, and its schedules do not run. Background starts return `principal_revoked` with
   `owner_revoked`. A team admin names a new owner, and the agent resumes only after that owner
   accepts. Grants are not transferred.
8. **Team agents** run scheduled team work under a team grant. The check verifies the team admin
   who issued that grant, and the grant dies with that admin's role.

The full rules are in
[../spec/05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check](../spec/05-identity-and-security.md#56-idpstatus-adapter-and-the-background-start-check)
and 5.7.

## Rejected alternatives

- **SCIM in v1.** This would be the clean push channel, but it is deferred by owner decision. It
  would also need every company IdP to be configured for outbound provisioning before the pilot.
  The adapter keeps that option open: a SCIM receiver later becomes another source of revocation
  events.
- **Relying only on short sessions.** This does not touch background work, and was the defect that
  the review found.
- **Checking the IdP only at grant issuance.** A grant issued before the disable would still work.
- **Assuming active when the IdP is unreachable.** This lets an outage hide a revocation. Lateness
  of background work is the accepted cost.
- **Service agents without an owner (pure technical accounts).** Nobody answers for their actions,
  and their rights cannot be capped by a human's rights.
- **Transferring grants to the new owner automatically.** The new owner would take on consent they
  never gave.

## Consequences

- Background work depends on IdP availability. An IdP outage delays schedules, and the UI shows
  "IdP unreachable, deferred".
- Size the IdP for fresh checks at starts, retries and protected boundaries without a
  positive-cache discount. [Chapter 5](../spec/05-identity-and-security.md) owns freshness and TTL.
- Installs whose IdP keeps refresh tokens valid after a disable must use the Keycloak admin
  adapter or write a webhook bridge. Otherwise background stays disabled.
- Revocation blocks new protected reads, output, delivery and claims even on in-flight turns
  and jobs. Residual local computation during shutdown grants no access. Already accepted effects
  follow [§4.14](../spec/04-planes-and-contracts.md#414-reconciliation-on-unknown-outcome).
- Re-enabling an account does not restore grants or tool connections.

## Verification

- Fill a positive cache, disable the principal mid-stream and retry with unexpired turn and job
  tokens. No new protected chunk, read, model reservation, MCP claim or continuation, even
  before the next heartbeat; stop the executor and retain settlement evidence.

- Disable a test user who has two schedules, a running job and a pending approval. Within one turn
  token lifetime no tool call by that user's agents succeeds. Schedules are `cancelled`
  (`principal_revoked`), offline grants are `revoked`, the job is cancelled, the approval is
  `cancelled`, and every step is audited.
- Block the IdP with a network policy. A scheduled run goes `deferred` and starts after the IdP
  returns. After the defer limit it is `skipped` and the owner is notified.
- With no adapter configured, the schedule and grant APIs return `background_disabled`.
- With the `oidc_refresh` adapter against an IdP that does not revoke on disable, the postflight
  fails with `adapter_does_not_detect_disable`.
- Disable a service agent's owner. The agent is `suspended`, and its next run returns
  `principal_revoked` with `owner_revoked`. A new owner's acceptance resumes scheduling without the
  old grants.

## Would change it

SCIM support in the hub after v1: revocation would arrive by push, and the per-start check could
become a fallback with a longer cache. An IdP standard for continuous access evaluation (CAEP/SSF)
in the company IdPs would serve the same purpose.