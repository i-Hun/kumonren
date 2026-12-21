# ADR-0039: Protected verification reserve on the hold tree

Status: accepted (21 December 2026).

Recorded from the first-slice agreement in
[i-Hun/kumoren#2](https://github.com/i-Hun/kumoren/issues/2) (21 December 2026): the Software
Factory on Kumoren is built as a data **pack** outside the Hub on existing contracts, and the
single Hub change is a protected reserve for verification capacity. This record writes that
change into the canon and keeps the rest of the plan out of the platform.

## Context

[§10.7.2](../spec/10-models-and-compute.md#1072-holds) earmarks a job slice only when that job is
submitted: the entire `limits.budget` is taken from the enclosing allocation, and if free funds
are short the same root is extended only by the shortfall or the job is refused. The hold tree
has owners `turn_id`, `call_id` and `job_id`
([§10.7.1](../spec/10-models-and-compute.md#1071-records)); it has no named purpose and no
protected minimum for a dependency that has not been submitted yet.

A retry of the same job does not open a second slice, so the keyed job ledger is already
correct. But a new implementation job or the implementation turn's model draw takes from the same
unlabelled free remainder. Nothing can reserve the part of the root that the verifier will need,
and the implementation retry can consume the last verifier allowance before anyone notices.
A failed verifier attempt that released its slice would reopen the same hole for the second
attempt.

The pack's verification receipt and resolved plan belong to existing contracts; they add no Hub
machinery. Only the protected minimum on the ledger is a real gap.

## Decision

1. **Reserve line on the existing hold tree.** At root creation the caller may add one child line
   with owner kind `reserve`, `purpose: verification` (the closed v1 value) and a `binding`. The
   line is an ordinary hold in the same tree, on the same accounts, under the same lock and the
   same `settled + reserved ≤ limit` invariant: one ledger, no second charge, no new endpoint.
   No reserve line is created when the pinned plan has no verifier.
2. **Binding, not a self-declared purpose.** The `binding` is the resolved verifier image digest
   (resolution happens at submit as in [§10.11](../spec/10-models-and-compute.md#1011-job-spec-kumorendevjobv1);
   the Hub compares the resolved digest, never the submitted tag), plus the verifier agent
   principal when verification is an agent turn. The Hub does not read the plan artifact: the
   caller copies the binding from the pinned plan into the reserve record at root creation.
   A slice may declare `purpose: verification`, but it draws from the reserve only when its
   **resolved job spec** matches the binding; otherwise it is an ordinary slice.
3. **Same root.** The verifier runs inside the implementation's root, as a job of the run or as
   a delegated call. A verifier dispatched as a separate execution opens its own root and gains
   nothing from the reserve.
4. **Open until root close.** The reserve stays open until the root closes or its run owner
   performs an explicit, audited release. A failed verifier attempt (infrastructure failure) does
   not release it. A pause pins it; a continuation inherits it like any outstanding allocation
   ([§10.7.2](../spec/10-models-and-compute.md#1072-holds)). Replay of root or job submit returns
   the same lines.
5. **Draw order and refusal.** Free funds available to any non-verification slice are
   `root free − open protected sub-allocations`; the §10.7.2 shortfall extension is computed only
   against unreserved free funds, so automatic extension cannot consume the reserve. A
   verification slice draws from the reserve first, then ordinary free funds, then by the
   §10.7.2 shortfall extension. A non-verification slice, or a slice whose resolved spec does not
   match the binding, that is blocked only by the protected minimum is refused before dispatch
   with `verification_reserve` (details: root, purpose, reserved amount). A verifier that
   exhausts the reserve and ordinary funds gets the ordinary `quota_exhausted`.
6. **Preview opens nothing.** Preview computes the reserve from read-only Registry reads and
   opens no hold, reservation or run; "preview spends nothing" holds by construction.
7. **Pack-side clarifications recorded with the same decision.** A verification receipt is a
   versioned declared artifact, not an extension of `result.json`; the Hub stores and ACLs it and
   does not interpret it; absence of a receipt is never a pass; raw environment values are hashed.
   Check definitions and the resolved plan come only from the pinned trusted pack or project
   revision, never from the candidate tree, and the resolved plan is pinned with
   `task_runs.plan_digest` ([§7.6.3](../spec/07-team-agents-and-tasks.md#763-task-workspace-and-artifacts)).
   Pack reviewer roles produce evidence only; the board reviewer remains the named human under
   [§7.6.2](../spec/07-team-agents-and-tasks.md#762-rules).

The spec carries the mechanics in
[§10.7.1](../spec/10-models-and-compute.md#1071-records),
[§10.7.2](../spec/10-models-and-compute.md#1072-holds),
[§10.13](../spec/10-models-and-compute.md#1013-artifacts-and-logs),
[§7.6.3](../spec/07-team-agents-and-tasks.md#763-task-workspace-and-artifacts) and the
[error catalogue](../spec/04-planes-and-contracts.md#49-error-catalogue).

## Rejected alternatives

- **Self-declared `purpose`.** Any slice, including an implementation retry, could tag itself
  `verification` and drain the reserve. The binding to a value the Hub verifies on submit keeps
  the purpose authorized without the Hub reading pack data.
- **Release when the verifier job closes.** The first verifier attempt that ends `failed` or
  unavailable would return its slice and the retry would compete with implementation again.
  Release belongs to root close or an audited owner action.
- **A separate root for the verifier.** The reserve protects only slices inside one root; a
  separate execution opens its own root and the protected minimum does nothing.
- **Extending `result.json` for the receipt.** Its fields are a specified hub-produced record;
  a versioned declared artifact avoids that schema change.
- **A second balance or a dedicated endpoint.** Another ledger would duplicate reservation
  semantics and `settled + reserved ≤ limit`. The reserve is a line in the existing tree.

## Consequences

- The implementation path can be refused before dispatch with a named scope instead of being
  started and starved at verification time; the refusal names the protected reserve.
- A root gains one extra hold row when its plan has a verifier; free-funds arithmetic subtracts
  open protected sub-allocations. Lock order and counters stay unchanged.
- Verification receives evidence only. Acceptance remains with the current human reviewer
  ([§7.7](../spec/07-team-agents-and-tasks.md#77-return-for-rework)); no agent claims acceptance.
- Elapsed-time targets and cost reporting stay telemetry and are derived outside the Hub.

## Deferred

Traceability connector (pack and adapter metadata for the slice, no new Hub type); cost and
elapsed-time derivation outside the Hub; acceptance-policy ADR after the pilot; no dependency on
afactory.

## Verification

- Tamper: the candidate changes a check definition; the otherwise unaffected receipt no longer
  qualifies because its check-definition digest differs from the pinned plan.
- Binding mismatch: an implementation job tagged `purpose: verification` with a different
  resolved image digest or agent principal does not draw from the reserve and is refused
  `verification_reserve` when blocked only by the protected minimum.
- Verifier retry after an infrastructure failure: the failed attempt does not release the
  reserve, and the retry still fits; a verifier that exhausts reserve and ordinary funds gets
  `quota_exhausted`.
- Pause → continuation keeps the reserve; replay of root or job submit returns the same lines;
  preview computes the reserve and opens no hold.
