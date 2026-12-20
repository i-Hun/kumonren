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

1. **One synchronous edge.** `ask_agent` pauses its caller and targets only a team or service
   agent. [§7.4](../spec/07-team-agents-and-tasks.md#74-synchronous-delegation-closes-b02)
   defines call identity, bounded waiting, outcomes and recovery. The depth and cycle check
   follows the active path, not completed siblings. Retry preserves the call; another deliberate
   question gets a new call and a fresh [§8.5](../spec/08-memory-and-knowledge.md) context.
2. **No ambient authority.** Narrow rights at each hop, including service credentials and
   delivery audience; never replace the root principal with the target owner. Children consume
   sublimits of the [§10.7](../spec/10-models-and-compute.md) root reservation, not fresh holds.
   [§5](../spec/05-identity-and-security.md) governs approvals. Audit every outcome (§7.5).
3. **No asynchronous escape.** Clarification can be an answer, never a callback. A delegated
   target cannot leave work behind, even through an equivalent tool. [BOARD](0017-task-workspace.md)
   is a separate exchange under independent authority, not a continuation. An unresolved effect
   blocks replay; losing the target is not proof of failure at the receiver.

## Rejected alternatives

- **No delegation in v1.** Contradicts owner decision 8 and pushes users to copy answers between
  agents by hand, which loses audit and rights narrowing.
- **Target acts with its own credentials and budget (service-account model).** The payer changes
  silently and the target's team credential widens the caller's access — the exact failure the
  review found.
- **Asynchronous delegated execution (mailboxes, subscriptions).** Allows background work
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
  task board only outside a delegated hop.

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
