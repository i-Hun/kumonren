# ADR-0024: Private team-agent state, single steward, derived-data ACL

Status: proposed (20 December 2026).

Closes review **B03** and **B04**. B03: the working state of a team or service agent (`ta:`) is
private per caller context and never served to another user; the only path from it to shared team
memory is a proposal decided by the one eligible §8.6.1 reviewer, who publishes a specific version into
`t:`. B04: every piece of derived data (retained facts, consolidated observations, compressed
history, session state, restored `KUMOREN_HOME`, exports) keeps provenance and the intersection of
the ACLs of its sources. The ACL is checked at every reuse. Protected context never goes to
unmanaged files or to automatic retain with wider access. When Kumoren Engine cannot keep protected and unprotected content
apart, the session becomes an isolated no-persist session. Specification:
[08-memory-and-knowledge.md §8.4–8.6](../spec/08-memory-and-knowledge.md#84-acl-model-and-derived-data-closes-b04).
Refines [ADR-0020](0020-memory-layer.md).

## Context

ADR-0020 introduced three memory levels (personal, team, organisation) on two carriers (Kumoren Engine
files in `KUMOREN_HOME` and a Hindsight memory service, adopt —
https://github.com/vectorize-io/hindsight). It also introduced governed promotion from personal
to team memory. It left two holes that the review called out.

1. **Team-agent memory leaked between members (B03).** A team agent served many members and kept
   one memory bank. Member A told the agent something only A may know, such as rows of a table A
   can read or the content of a private thread. Later, member B asked the same agent, and recall
   returned A's content. The bank was also readable by members' own agents, so the leak did not
   even need the team agent. Promotion to team memory had "one or more approvers" and no rule
   for which version was approved. A steward could approve text that changed after the review.
2. **Derived data lost its ACL (B04).** Summaries, Kumoren Engine context compression, `MEMORY.md`
   rewrites, Hindsight observations and restored workspace snapshots are computed from inputs
   with different readers. Nothing tracked those readers, so a person who lost a group kept
   reading the group's data through their own agent's compressed history or a restored snapshot.
   Automatic retain also copied team and source-system content into the personal bank, which made
   the copy readable on terms wider than the source.

The owner decided (decision 4 of 20 December 2026) that v1 has exactly one steward per team and no
second approver, and that private team-agent state must not be shared through any path other than
a steward decision.

The ACL-as-tags model resembles the tag and bank model of Hindsight (adopt). Hindsight provides the
storage, recall and consolidation primitives. It does not provide the derivation rule, the context
tag set, the steward or the restore drop list. Those are own, no reference.

## Decision

1. **ACL tags, conjunctive.** Every memory item, session and memory file carries a non-empty set
   of ACL tags (`user:`, `team:`, `group:`, `src:<system>:<object>`, `ctx:`, `pii`). A principal
   reads an item only if it satisfies every tag. A write without tags is refused. Use
   [§8.4–8.6](../spec/08-memory-and-knowledge.md) for tag evaluation and publication. `ctx:`
   restricts working state to its exact caller context, not every personal fact to its creating
   conversation. `pii` never authorizes publication. Unknown policy or provenance denies.
2. **Derivation is intersection.** A derived item's readers are the intersection of its inputs'
   readers, which is the union of their tags. The hub computes the tags, not the agent. Hindsight
   consolidates only within one tag set.
3. **Context tag set per turn.** The tag set of a turn is the union of the tags of everything that
   entered the model context. This covers recall hits, tool results (tagged by the MCP gateway from
   the tool's narrowed resource selector, [chapter 9](../spec/09-registry-skills-mcp.md)), delegated
   answers and team files. Use the **union** of runtime-reported and Hub-recomputed tags,
   even when incomparable. Missing provenance blocks reuse, not just automatic retain.
4. **Protected context.** Context whose tag set is narrower than the default audience of a carrier
   is protected for that carrier. Protected context is never written to unmanaged files
   (`MEMORY.md`, `USER.md`, `skills/`, `work`). The runtime disables memory-write and
   skill-write tools once a session becomes protected. Protected context is never retained
   automatically into a bank with wider readers. Retain into `u:` keeps the full tag set, so the
   fact stays invisible while a tag is unsatisfied.
5. **Isolated no-persist session.** Before inseparable mixing or compression, enforce
   [§8.4](../spec/08-memory-and-knowledge.md) isolation. No retain or unmanaged writes.
   Tell users separately whether a protected conversation record remains subject to export
   and deletion; do not equate disabling long-term recall with erasing the transcript.
6. **Checked at every reuse.** Tags are evaluated at every recall, UI read, proposal display,
   restore and export, never only at write time. Group changes take effect at the next reuse.
   Only the trusted hub opens the original snapshot. It verifies provenance, filters out
   disallowed sessions, files and derivatives and signs a fresh view before any pod transfer
   (ADR-0028). Unknown or unavailable ACLs never permit release. A prior handle does not
   bypass a live recheck.
7. **Private working state.** [§8.5](../spec/08-memory-and-knowledge.md) owns partitioning,
   lifetime and deletion. Delegated scope uses the complete [§7.4.2 call identity](../spec/07-team-agents-and-tasks.md#742-chain-depth-and-identifiers),
   not just chain and principal. No token grants access to another caller's `ta:` bank.
8. **Single steward, version-bound publish.** Follow §8.6 for the one eligible human decision
   maker, including the independent substitute on a steward's own proposal. Use the same check
   for viewing and deciding. Consent binds the exact excerpt, audience, sources and revision;
   changed content requires fresh consent. The Hub commits the version and decision together;
   indexing is not publication. A missing eligible reviewer never permits self-approval.
9. **Consent is not declassification.** [Publication](../spec/08-memory-and-knowledge.md) may
   release only the proposer's own container restrictions with explicit consent and
   `acl_widening_confirmed`. Preserve versioned provenance and inherited `src:` and `group:` tags
   on every team version. Reject prohibited inputs (`acl_widening_denied`). Every read, including
   search, recall and restore, must verify live rights on all sources; missing evidence denies.
   Rewrites inherit restrictions unless independently sourced and reviewed as new proposals.
10. **Rejected means never recalled.** Proposals live only in hub tables. Rejected, withdrawn and
    expired proposals never reach Hindsight or any recall.
11. **Stated limit.** What a human has already read or copied out of Kumoren cannot be revoked.
    Revocation stops future reads and reuse by agents and in the UI. The UI says so in the
    forget and erase dialogs.

## Rejected alternatives

- **One shared bank per team agent with per-item ACL filtering only.** This would filter by the
  caller's groups. It would still serve A's conversation-specific content to B whenever B has the
  same groups, and the review's case is exactly that: content that is private to a conversation,
  not to a group. Per-context banks make the boundary structural.
- **Two approvers (steward plus team admin) for every publish.** This is safer on paper, but the
  owner rejected it for v1: it doubles queue latency for small teams, and the version-bound publish
  and explicit widening carry the risk. See §8.6.1 for substitution.
- **Team tag alone after publish.** This loses upstream restrictions as soon as group membership
  or an object's permissions change.
- **Recompute ACL only at write time.** This is cheaper, but a group change would never reach
  existing derived data, which is the second B04 failure.
- **Strip protected content from compression summaries heuristically.** This cannot be verified.
  The isolated no-persist session is coarse but testable.

## Consequences

- Team agents have no memory across callers except what a steward published. This is the intended
  behaviour and is visible in the UI: "the team agent remembers your conversations with it only
  for you".
- Loss of a group can hide even a person's own derived facts. Do not expose hidden-item
  counts through another caller's private context.
- Isolated sessions lose long-term memory for mixed conversations. The rate of isolated sessions is
  a quality metric ([chapter 14](../spec/14-performance-and-quality.md)).
- MCP servers must declare a resource selector with result tags, or their results carry the
  connection-wide tag and are protected for every personal carrier.
- The error catalogue of [chapter 4](../spec/04-planes-and-contracts.md#49-error-catalogue) gains
  `memory_unavailable`, `acl_widening_denied` and `steward_unassigned`.
- Restore takes longer by the drop-list computation, bounded by the number of sessions in the
  sidecar.

## Verification

- B03 before/after test: member A proposes a fact. Before the decision and after a rejection,
  member B's agent recalls nothing of it and B's UI shows nothing. After publishing version *n*, B
  recalls exactly version *n* with the citation `t:<team>` version *n*, and nothing from A's `u:` or
  from the proposal's sources. Repeated with a team agent: A's `ta:` context is never visible to B.
- A publish against a changed target writes nothing and moves the proposal to `rebase_needed`.
- A publish whose source ACL contains a `src:` tag that not every member satisfies is refused with
  `acl_widening_denied`. Revoke after a successful publish and repeat with the connector down:
  search, recall and restored copies must reveal nothing.
- B04 group change after compression: a separable session that compressed group data, then the group is
  removed. The next recall, UI read and export of the person hide the derived summary and facts.
- AT-B04 mixed restore: revoke access to one of two sessions in the same snapshot. Restore
  the ordinary session, omit the restricted one and its derivatives, and verify **zero**
  restricted bytes at pod ingress. Audit the exclusion by session id without content. Repeat
  with an old handle and with the source offline; neither releases protected bytes.
- In a protected session, attempts to write `MEMORY.md` or skills are blocked before write. Automatic
  retain into a wider bank does not happen.
- Give runtime and Hub incomparable restrictions (`group:A`, `src:B`); revoke either in turn.
  Search, export and restore reveal nothing. A personal fact without a context restriction can
  cross conversations of its owner; a `ctx:` fact cannot. Deny publication with `pii`.
- Test departure with no active session or schedule. Verify immediate denial on detection,
  durable deletion under §8.5 even after worker restart, and no resurrection on restore.
