# ADR-0034: Approval card and scopes

> Post-probe amendment to `5d6d9df`: §5 owns the pending card transition; §4.14 owns claim and retry semantics.

Status: accepted (20 December 2026).

Closes review **B14**: one approval card for web and Mattermost, explicit scopes, answer bound to
identity, audience and request version, timeout = deny, first valid write wins across channels, and
tool permission kept apart from acceptance of a task result.

## Context

Mutating tool calls can require a human decision. The earlier design said "the user gets
Approve/Deny in the channel" and left four questions open:

- what the human sees;
- what one click permits (this call, similar calls, or calls forever);
- who may click;
- what happens when the browser and the Mattermost thread both show the request and two answers
  arrive.

Messenger buttons are also a weaker authentication path than a browser session. The review found
that "approve" could be read as consent to a whole class of actions, and that a duplicated card
could produce two decisions. It also found that approving a tool call was being confused with
accepting a task result.

## Decision

1. **One card, one row.** The approval is a durable hub row. The web UI and the Mattermost adapter
   render the same row; neither channel keeps its own state. The card shows:
   - the initiator (human, agent and delegation chain);
   - the target (system, MCP server, tool and version, resource);
   - the arguments, canonical and masked for fields marked `secret`;
   - the changes, as a diff or preview where the tool provides one;
   - the deadline, the scope choices, the audience, the rule that required approval, and the state;
   - `request_version`, `params_hash` and `operation_key`.
2. **Scopes.**
   - A simple "Approve" means **`once`**: it is bound to the operation key, the parameters hash and
     the request version, and it is consumed by one successful `mutations:authorize`.
   - **`session`** is bounded by [§5.4.4](../spec/05-identity-and-security.md#544-authority-lifetimes)
     and §5.9.3, including Mattermost. No computable end, no offer. Neither another
     session nor a delegated child inherits it merely by matching a resource.
   - **`always`** is not an answer. It opens a request for a **managed grant**. That grant has its
     own independent reviewer, expiry, constraints and invalidation rules (§5.10).
3. **Answer binding.** An answer is accepted only if all of these hold:
   - the identity is verified: a web session, or a Mattermost user linked to `(iss, sub)` with a
     verified action secret;
   - require both frozen and current audience per §5.9.4. For delegation only the
     root human qualifies; service ownership or team administration cannot substitute;
   - the identity is not revoked ([ADR-0022](0022-background-start-check-and-revocation.md));
   - `request_version` and `params_hash` match the latest request; stale buttons in either channel return `approval_stale` before the state check;
   - the locked update checks pending state, current evidence versions after external
     status fetch and Hub time strictly before deadline;
   - a compare-and-set on the row succeeds in an epoch-checked transaction
     ([ADR-0026](0026-hub-leadership-sessions-epoch.md)).
4. **Races.** The first valid write wins. Every later answer for that same version from any channel returns
   `approval_already_answered` with only currently disclosable state. Show a
   decision maker only for an actual decision, never for expiry.
5. **Timeout = deny.** At the deadline a pending card expires. Refuse later answers.
   Deliver `denied: timeout` only when eligible under §5.9.6; an unresolved earlier
   attempt still requires reconciliation.
6. **Changed parameters.** A changed request supersedes the card and raises the
   version. It cannot reuse an operation key already bound to different arguments. An approved card whose hash no longer matches yields `approval_stale` at authorize
   time, and nothing is executed.
7. **High-risk cards are web-only** when policy says so. Mattermost then shows them read-only with
   "Open in web".
8. **Tool permission ≠ task acceptance.** An approval permits one tool operation (or a bounded set,
   for `session`). Acceptance of a task's result is a separate act on the task card. Neither
   implies the other.
9. **A retry needs authority of its own.** A successful `mutations:authorize` consumes `once`
   atomically even if failover occurs before send. Expiry of the resulting grant, a lost
   response or an Oban redelivery never restores consent. If a repeat is safe under ADR-0026,
   park the operation for a fresh `pending` card on a `pending_approval` checkpoint with a higher `request_version`
   after consumed `once`. Keep the original consumption in audit. Show prior attempts and any
   uncertainty. Keep the subject, target, logical step, `operation_key` and `params_hash`
   unchanged. Reject changes; a different action requires a separate operation.
   For a `session` or managed grant recheck live scope and expiry; do not reuse an earlier
   authorization. Every send requires a new `mutations:authorize` checking current rights,
   epochs, policy, binding, budget and deadline. Denial, timeout or revocation blocks new claims (§4.14), not accepted attempts.
   Approval cannot make an unsafe unknown outcome retryable.

Apply [§5.9.1](../spec/05-identity-and-security.md#591-when-an-approval-is-required)
without exceptions. Test taint plus a managed grant, then a retry after consumed
`once`: neither bypasses fresh consent. Block the answer lock until deadline:
no grant, no fictitious answering user.

## Rejected alternatives

- **Separate approval objects per channel, synchronised.** This produces two sources of truth and
  makes double decisions possible.
- **"Approve" meaning "allow this tool from now on".** This turns a single consent into a standing
  permission without review. "Always allow" is kept only as an idea and moved to the
  managed grant with a second person.
- **Unbounded `session` scope** ("until the agent stops"). Agent sessions can last days. The scope
  must have an end the human saw.
- **Timeout = retry the request.** Silent repetition trains people to click without reading. A
  timeout ends that request; it is not the retry path for a consumed approval.
- **Mattermost-only approvals for everything.** A messenger account takeover would then approve
  production writes.
- **Approving the task result and the tool call in one click.** These are different questions,
  asked of possibly different people at different times.

## Consequences

- Each mutation that needs approval adds a durable row and a round trip. The deadline makes the
  agent's wait bounded, and the conversation resumes with a denial notice on expiry.
- Tool authors should provide a `preview` operation, or the card shows arguments only.
- Approvers see more detail than a yes/no prompt. Long arguments are truncated in Mattermost with
  a link to the web card.
- `always` needs a second human and is therefore slower. This is deliberate.
- The audit gains approval transitions as first-class events, searchable by chain and decision.

## Verification

- Answer one card "approve" in Mattermost and "deny" in the web within 100 ms. One decision is
  stored, and the other channel shows "already answered" with identity and time.
- After approval, change one argument. `approval_stale` is returned and no upstream call happens.
- An unanswered card expires at the deadline, and the agent gets `denied: timeout`. A later click
  is refused.
- A Mattermost user outside the audience, or one who is not linked, gets 403 and the card stays
  pending.
- `session` stops applying at its displayed end. `always` never activates without a second
  person, and self-approval returns `self_approval_forbidden`.
- Approving a tool call on a task leaves the task's acceptance state unchanged.
- Reconnecting the browser restores the card from the row without re-sending an answer (part of
  the ADR-0018 slice).
- AT-B06 / AT-B14: fail over after `authorized` but before dispatch. The old grant expires;
  zero sends until a new approval after `once`, then one send and one effect on success.
  Lose a response after a keyed receiver commits, with and without leader change. Before fresh
  approval there is one send; after approval and reauthorization a second same-key send may
  recover the result, still one effect. Never exceed three sends total. Test `natural` with
  identical arguments and one resulting state. Repeat with valid, expired and revoked session
  and managed grants; only a current, rechecked grant can authorize a repeat without a new card.
  For unsafe unknowns, even a new click produces zero additional sends.

## Would change it

Messenger platforms that offer strong per-action re-authentication, such as step-up login inside
the message, would remove the web-only rule for high-risk cards. Upstreams with native
human-in-the-loop approval APIs would let the card delegate the decision record to them.
