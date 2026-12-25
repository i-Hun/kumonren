# ADR-0039: Protected verification reserve on the hold tree

Status: accepted 2026-12-21. From [i-Hun/kumonren#2](https://github.com/i-Hun/kumonren/issues/2): the Software Factory is a data pack outside the Hub; this is its only Hub change.

## Context
[§10.7.2](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/10-models-and-compute.md#1072-holds) earmarks a job slice only at submit; the hold tree has no protected minimum for an unsubmitted dependency, so an implementation retry or model draw can consume the verifier's allowance.

## Decision
1. **Reserve line.** At root creation the caller may add one child hold: owner kind `reserve`, `purpose: verification` (closed v1 value), `binding`. Same tree, accounts, lock and `settled + reserved ≤ limit`; no second ledger or endpoint. None if the pinned plan has no verifier.
2. **Binding.** Verifier image digest resolved at submit (§10.11; never the tag), plus the verifier agent principal when verification is a turn. The caller copies it from the pinned plan; the Hub never reads the plan. Only a slice whose **resolved job spec** matches draws from the reserve.
3. **Same root.** The verifier runs inside the implementation's root (job or delegated call).
4. **Open until root close** or an audited owner release. A failed verifier attempt does not release it; pause pins it; continuation inherits it; replayed root or job submit returns the same lines.
5. **Draw order.** Non-verification free funds = `root free − open protected sub-allocations`; the §10.7.2 shortfall extension uses unreserved funds only. Verification draws reserve, then free funds, then shortfall extension. A non-matching slice blocked only by the minimum is refused before dispatch with `verification_reserve` (root, purpose, reserved amount); an exhausted verifier gets `quota_exhausted`.
6. **Preview opens nothing**: read-only Registry reads; no hold, reservation or run.
7. **Pack side.** The receipt is a versioned declared artifact, not part of `result.json`; the Hub stores and ACLs it, never interprets it; no receipt is never a pass; raw environment values are hashed. Checks and plan come only from the pinned pack or project revision, never the candidate tree; plan pinned by `task_runs.plan_digest` ([§7.6.3](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/07-team-agents-and-tasks.md#763-task-workspace-and-artifacts)). Pack reviewers produce evidence only; the board reviewer stays the named human (§7.6.2).

Mechanics: §10.7.1, §10.7.2, §10.13, §7.6.3, [error catalogue](https://github.com/i-Hun/kumonren/blob/1b2283f1d56e84939cefd996ffaeb92fdfaefd8d/docs/spec/04-planes-and-contracts.md#49-error-catalogue).

## Consequences
- One extra hold row per root with a verifier; lock order and counters unchanged.
- Acceptance stays with the human reviewer (§7.7); timing and cost are telemetry outside the Hub.
- Deferred: traceability connector, cost derivation, acceptance-policy ADR; no afactory dependency.
