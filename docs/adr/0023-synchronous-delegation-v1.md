# ADR-0023: Synchronous delegation to team and service agents in v1

Status: accepted (20 December 2026).

Closes review **B02**: delegation in v1 is a synchronous call through the hub to a team or service
agent only; root depth 0, at most two edges; rights at each hop = current user rights ∩ narrowed
parent rights ∩ target rights (data rows, tools, memory, answer audience); service keys never widen
access; a resource that cannot be narrowed is denied; new turn token per hop; taint, deadline,
cancellation and total budget are inherited; the original caller pays; the whole chain is audited
including denials, cost and actual model. Specification:
[07-team-agents-and-tasks.md §7.4–7.5](../spec/07-team-agents-and-tasks.md#74-synchronous-delegation-closes-b02).

## Context

Earlier documents deferred agent-to-agent calls and, at the same time, said that team agents act
with team credentials and the team budget for any member who uses them. The review pointed out two
consequences: an ordinary call to a team agent silently changes the payer, and a call chain
A→B→C could give C a right that was lost at B (for example rows of another team reachable through
B's team credential). The owner decided (decision 8 of 20 December 2026) that delegation is in v1
in a restricted form: a synchronous call to a team or service agent, rights as the intersection of
the user's rights and the target's, depth at most 2, audit of the whole chain, quota charged to the
caller.

The idea of an agent asking another agent only through a mediating policy layer comes from
Telegram Dictator (idea — https://github.com/TelegramMessenger/Dictator/blob/main/docs/architecture.md);
the assignment model of people and agents comes from Multica (idea —
https://github.com/multica-ai/multica). Neither supplies the guarantees below; they are own, no
reference.

## Decision

1. **Mediated, synchronous call.** An agent calls another agent only through the hub, with the
   `ask_agent` tool. The caller's turn pauses at a `pending_call` checkpoint and receives exactly
   one outcome (answer, denial, failure, cancellation, expiry, `target_busy`) as the tool result in
   a continuation turn. There is no callback or later message from the target.
2. **Targets.** Only team and service agents. Personal agents are never targets.
3. **Depth and cycles.** Root depth 0; at most two edges (A→B→C). An agent may appear only once
   in a chain. One outstanding call per caller turn (no fan-out in v1). These are constants.
4. **Rights.** For hop *k*: R_k = U_now ∩ R_{k−1} ∩ T_k over four dimensions — tools with scopes
   (stricter approval mode wins), data rows (resource selectors enforced by the MCP gateway),
   memory banks and operations (plus a fresh `ta:` scope for the call), and the answer audience.
   Omission defaults to the original caller before intersection. Empty means nobody, including
   on return: no content or attachments in thread, web or DM. Verify recipients again at delivery.
   U_now is re-read at hop start and at every heartbeat. A team credential is used only through the
   narrowed selector; a tool that cannot be narrowed is removed, and if the target marks it
   required the call is denied with `narrowing_impossible`. Approvals inside a hop are addressed to
   the original human caller and show the chain. Nonhuman roots cannot supply human consent; deny when required. No allowed common model → `model_not_allowed`.
5. **Tokens and inheritance.** Each hop gets its own turn token (`sub` = target, `act` = original
   caller, `kch` = chain id, call id, depth, payer); gateways reject depth > 2. Taint, deadline
   (child ≤ parent − 10 s; default 5 min; maximum 15 min), cancellation and the total budget are
   inherited.
6. **Payer.** Every reservation and settlement in the chain is charged to root accounts (§10.7: human and team, or sponsoring team for service/team grants).
   Target membership creates no additional debit; the target's `max_cost_per_call` caps the call.
7. **Bounded waiting.** A busy target has a bounded queue (default 4 calls, 30 s wait, never beyond
   the deadline); overflow or timeout returns `target_busy` (`429`, not retried automatically).
8. **No life after the call.** When the outcome is delivered the hub cancels anything the target
   left pending for the call: checkpoints, jobs, background processes. A target cannot schedule
   work, write the caller's `u:` bank, write `t:` directly, or post to a messenger.
9. **Audit.** Events `call.requested`, `call.denied` (with rule and reason), `call.started` (with
   the narrowed rights), and `call.answered` / `failed` / `cancelled` / `expired` (with duration,
   reserved and settled cost, actual model and route per model call, approvals, artifacts), keyed
   by `chain_id`, `parent_call_id` and `call_id`. Denials are audited even when no call row exists.

## Rejected alternatives

- **No delegation in v1.** Contradicts owner decision 8 and pushes users to copy answers between
  agents by hand, which loses audit and rights narrowing.
- **Target acts with its own credentials and budget (service-account model).** The payer changes
  silently and the target's team credential widens the caller's access — the exact failure the
  review found.
- **Asynchronous messages between agents (mailboxes, subscriptions).** Allows background work
  after the call ends, unbounded chains and late answers into conversations whose rights changed.
- **Unbounded or configurable depth.** Rights analysis, cost bounds and audit views grow with
  depth; two edges cover the pilot cases (personal agent → team agent → service agent).
- **Calling personal agents.** A personal agent holds a user's private memory and connections;
  making it callable by others would create a path to that data under someone else's request.
- **Policy engine (Cedar, OPA) for v1.** The intersection is computed by the `Authorizer` over our
  own tables ([ADR-0005](0005-access-layer-and-policy-engine.md)); a policy engine can be added
  behind the same interface later.

## Consequences

- MCP servers that hold team credentials must declare a narrowable resource selector in the
  registry, or their tools are unavailable in delegated hops.
- Team agents become a contention point (one turn at a time); `target_busy` is a visible, metered
  outcome, and capacity planning must count delegated turns.
- Users see one more screen (delegation chain) and one more approval context (approvals from a
  hop of a chain).
- Delegated hops cannot use long compute jobs beyond the call deadline; such work belongs on the
  task board as an assigned task, not in a call.

## Verification

- A→B→C allowed without widening: the chain view and audit show each hop's rights as a subset of
  the previous hop and of the user's current rights; cost is charged only to the original caller.
- A third hop is denied with `depth_limit` and no token is minted; cycles are denied with `cycle`;
  calls to personal agents with `target_personal`.
- Mutual calls of two team agents in two chains end within the queue wait with an answer or
  `target_busy`.
- A team credential with access to two teams' rows returns only the caller's team rows in a
  delegated hop; a non-narrowable required tool causes `narrowing_impossible`.
- Revoking the user mid-chain stops every hop within one heartbeat.
- After an answer, the target has no running turn, checkpoint, job or background process left for
  the call.
- Every model call in every hop has the actual model and route in the audit.
