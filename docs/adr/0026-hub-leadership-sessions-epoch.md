# ADR-0026: Hub leadership, sessions and epoch-checked mutations

Status: accepted (20 December 2026).

Closes review **B06**: leadership and `LISTEN` on dedicated direct connections, fencing on session
loss, epoch and permission checks before every mutation, approval bound to operation, parameters
hash and deadline, retry with the same operation key, and reconciliation instead of blind retry
when the outcome is unknown.

## Context

The hub runs as a leader and a standby. The leader owns the agent session actors and Oban dispatch.
It also authorizes mutations that gateways carry out in external systems. The design so far
assumed a PostgreSQL advisory lock for leadership and `LISTEN/NOTIFY` for wake-ups. The review found
three gaps:

1. Session-level advisory locks and `LISTEN` belong to a server session. Behind a transaction-mode
   pooler (PgBouncer, a cloud proxy) the server session changes between transactions. The lock can
   then be held by a connection nobody controls, and notifications can go to nobody.
2. Nothing stopped an old leader from writing after a new leader was elected. A paused VM or a
   network partition makes this an ordinary event, not an exotic one.
3. External actions (tool calls, messenger posts, job submissions) were retried after timeouts. A
   timeout after sending does not tell whether the upstream performed the action. A blind retry
   can duplicate a payment, a message or a database write.

## Decision

1. **Three connection classes via Ecto SQL/Postgrex.** These are one leadership session and one or two listener
   sessions, each **direct** to the primary and never pooled, plus a transactional pool that may go
   through a pooler. When `database.url` points at a pooler, `database.directUrl` is mandatory. The
   external preflight verifies that the direct endpoint keeps an advisory lock across two
   transactions and receives a `NOTIFY`.
2. **Leadership with an epoch.** The lock is `pg_try_advisory_lock` on the leadership session.
   Acquiring it increments `hub_leadership.epoch` on the same session. Use the server idle
   timeout and local dispatch lease of [§4.11.2](../spec/04-planes-and-contracts.md#4112-leadership),
   not TCP liveness. That contract owns standby polling and renewal.
3. **Fencing on session loss.** On lease expiry, a failed check or a closed leadership session, the
   leader stops dispatching. It refuses `turns:next` and `mutations:authorize`, pauses Oban and
   reports not Ready. It can lead again only by acquiring the lock again, which bumps the epoch.
4. **Notifications are hints.** Every notified fact is also a row with a sequence number. Consumers
   scan after reconnect and every 30 s.
5. **Oban follows hub leadership** through a Kumoren peer module. Every Oban worker that changes
   state performs the epoch check.
6. **Session epoch per agent.** It increments on failover takeover, forced reset, pod replacement
   and suspend. It is carried in the turn token and in a request header.
7. **Epoch-checked mutations.** Every Hub domain mutation takes
   `SELECT … FOR SHARE` on the leadership row and, where an agent is involved, the agent row. It
   aborts with `stale_epoch` on mismatch. Before locking, enforce both statement and idle-in-
   transaction limits plus an independent PostgreSQL 16 backend termination watchdog for total
   transaction age (§4.12, §11). Fail closed without enforcement. The epoch publisher takes the
   exclusive lock instead and uses the separate §4.11.2 budget. Every external mutation goes through
   `mutations:authorize`. That call checks the token, both epochs and the principal state, re-runs
   `Authorizer` on current data, and checks the approval binding: `operation_key`, `params_hash`,
   `request_version` and deadline ([ADR-0034](0034-approval-card-and-scopes.md)). It returns a 30 s
   single-use mutation grant bound to the key and hash. Consume `once` atomically on successful
   authorization, not at send or response. The online `dispatched` claim commits acceptance,
   not delivery. Apply the non-renewable send deadline and revocation ordering of §4.14.
   Only a receiver fence at effect commit can guarantee a strict cutoff; otherwise refuse
   writes requiring one.
8. **Operation keys.** Kumoren Engine assigns `opk_…` before the first
   attempt and persists it with the step state and the canonical final arguments digest. A model
   call id alone is not a key, and one effectful call per invocation is the limit.
   `(subject, operation_key)` is unique with a parameters hash. Retries reuse the key, including scheduled occurrences (§4.13). A different
   hash under the same key is `operation_key_conflict`.
9. **Reconciliation by idempotency class.** On failover, expire old `authorized` grants
   (provably pre-send). Treat `dispatched` without a confirmed outcome as `unknown`, even if a
   crash might have preceded the network write. Move `unknown` to `reconciling`. Confirmed
   success ends the operation. Reauthorize `reconcilable` probes and disclosure separately (§4.14); record `not_performed` only
   with proof. Escalate unresolved probes and `none` to `needs_human`, never blind retry.
   Only verified `keyed` receiver deduplication or `natural` idempotence permits a repeat
   despite uncertainty, with identical subject, target, key and arguments, bounded backoff
   and at most three send attempts total. Otherwise stop for human reconciliation.
10. **Retry authority.** From pre-send expiry or eligible reconciliation, wait for fresh
    approval if `once` was consumed, even if no bytes left the gateway. Never resurrect a
    grant. A still-applicable `session` or managed grant must pass live checks again. In all
    cases require fresh `mutations:authorize` under current epochs, ACL, budget and deadline
    before returning to `authorized`. Denial, revocation, changed binding or exhaustion stops
    dispatch; unresolved effects stay visible for reconciliation. This is gateway recovery,
    not an instruction to replay the model turn (ADR-0034).

The full contract is in
[../spec/04-planes-and-contracts.md#411-hub-leadership-and-sessions](../spec/04-planes-and-contracts.md#411-hub-leadership-and-sessions)
through 4.15.

## Rejected alternatives

- **Leadership through Kubernetes Lease objects.** This would need a ClusterRole-free
  coordination API, and it still requires fencing tokens in the database, because the Lease and the
  database can disagree during a partition. The advisory lock plus epoch keeps the fence where the
  writes happen.
- **Erlang distribution and `:global` for leadership.** Netsplits in BEAM clusters resolve by
  choosing a name owner, not by fencing writes. Two leaders could commit until the split heals.
- **Leadership and `LISTEN` through the pooler.** These are incorrect by construction (Context 1).
- **Relying on local JWT validation for mutations.** A token signed before a revocation or failover
  stays valid for its lifetime. Reads that expose no protected data may rely on the local check;
  protected reads (memory, audit, workspace, schedules and artifacts) require current rights and
  fail closed with 403 after revocation. Mutations never rely on it.
- **Retrying every failed mutation with exponential backoff.** This is safe only for receivers that
  deduplicate, and it duplicates effects elsewhere.
- **Exactly-once via distributed transactions with upstreams.** No upstream in scope supports it.

## Consequences

- Installs behind a transaction-mode pooler need a second, direct database endpoint. The preflight
  and the installation chapter say so, and the error message names the setting.
- [§4.11.5](../spec/04-planes-and-contracts.md#4115-failover-sequence) budgets takeover;
  safety takes precedence. Resolve committed yields before classifying interrupted attempts.
  [§4.6](../spec/04-planes-and-contracts.md#46-turn-lifecycle) alone governs recovery eligibility.
- External writes require online authorization and a separate dispatch claim. Reconciliation
  reads require live permission; local token validation alone is insufficient.
- Tool authors must declare an idempotency class. Undeclared tools are treated as `none`, which
  sends unknown outcomes to a human. This is deliberate friction.
- Some outcomes need a human decision (`needs_human`). The UI must offer a reconciliation card.

## Verification

- Preflight: a direct endpoint holds an advisory lock across two transactions and receives a
  `NOTIFY`. A pooler-only configuration fails with a named error.
- Chaos test: kill the leader's network for 20 s during a load of 50 agents. There is no instant
  at which both replicas dispatch, and writes by the old leader after the new epoch fail with
  `stale_epoch`.
- Freeze the leader with TCP alive. Verify lock transfer before thaw and no dispatch on stale
  replies after thaw. Fail readiness if server idle enforcement is missing.
- Freeze a PostgreSQL 16 client holding the epoch fence and separately loop short statements.
  Verify the total lock budget and old commit rejection (§4.17). Pause either side of claim,
  revoke and switch leaders: no new claim, no replay and no stale effect at a strict receiver.
- Dropping all `NOTIFY` messages for 5 minutes delays work but loses no mailbox entry, approval
  answer or job event.
- Drop the connection after an upstream receives a `reconcilable` call and before the answer. The
  operation goes `unknown` → `reconciling` → `succeeded` without a second call. For a `none` tool,
  a reconciliation card appears and no automatic retry happens.
- Change one argument after approval. `mutations:authorize` returns `approval_stale` and the
  upstream receives nothing.
- In the queue checks of the performance chapter, counted lost and duplicated external actions
  across re-election, subscription recovery and a database break during submit are zero.
  Count authorised transport attempts separately from external effects (AT-B06 and AT-B14).
- Kill a pod during a mutating call. The attempt is `interrupted`, the turn is `lost`, and no
  recovery turn is created while the operation is `unknown`; after reconciliation proves a known
  outcome, at most one recovery turn runs and the confirmed action is not repeated.

## Would change it

A move to a database that offers native fencing tokens for leases. Hosting the hub on a platform
where a single writer is guaranteed externally. Wide upstream support for idempotency keys, which
would shrink the reconciliation path.