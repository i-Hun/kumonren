# ADR-0014: Kumoren Engine — one native Gleam agent loop from v1

Status: accepted (20 December 2026). Complements [ADR-0018](0018-hub-and-ui-elixir-liveview.md)
and [ADR-0019](0019-review-items-and-v1-guards.md).

## Context

We need a model to decide what to do next without letting it rewrite the evidence
of what it did. A tool result may exceed the context window; a wait for approval
or compute may outlive the pod. Neither requires saving a live call stack.

Hermes is a historical functional reference only (see the [upstream experiment](../spec/hermes-probe.md)).
The [FreeHand loop](https://github.com/microsoft/FreeHand/blob/deb58939a78916349ffe50c50deeae555c7e770f/src/freehand/runtime/agent.py#L1869-L2000)
and [paper](https://arxiv.org/abs/2612.02442) illustrate minimal ReAct only.
Neither supplies code, dependencies or an extension API.

## Decision

- Build and ship **Kumoren Engine** in `kumoren-runtime`, written in Gleam on
  BEAM/OTP. This is the only engine, for chat and tools alike. No Python adapter,
  fork, second implementation, third-party hooks or plugins, or self-update.
- The model chooses strategy, tools and working context. It can page, omit or
  summarise observations and finish or request another step. The hub keeps full
  results separately as access-controlled artifacts. Summaries inherit source
  restrictions; removing text from the prompt never removes provenance or taint.
- The platform owns the immutable audit trail, budgets, deadlines, ACLs,
  confirmations and durable checkpoints. It validates each proposed action,
  rejects mixed or parallel effect batches and permits at most one effectful
  call per invocation. Persist the accepted assistant message, pending state,
  operation key and canonical argument digest at the hub **before dispatch**.
  Only the gateway executes an approved effect. Return completed history with
  matched results to a fresh invocation, never a pending call to reissue. The model cannot grant
  permission, increase limits or declare an uncertain effect safe to repeat.
- Use the model gateway with an explicit authorised model, never a default.
  A requested switch takes effect at the next turn under ADR-0030; record the
  actual model on each request. Hub and gateway enforce the model claim and
  usage ledger, including helpers and retries. No implicit helper or fallback route.
- At a wait, commit the versioned step, context references and pending operation
  to the hub and yield. Resume in a fresh invocation after checking current
  authority, epochs and remaining budget. Deduplicate continuations by checkpoint;
  reconcile uncertain effects before recovery (ADRs 0026, 0027 and 0034).
- `KUMOREN_HOME=/home/agent/.kumoren` is private. Trusted `config.yaml` is
  rendered read-only. Skills are data, never executable code. Local SQLite
  `state.db` is a disposable cache, never a checkpoint or session authority.
  Only an eligible personal pod has a terminal. Its private temporary user home and package
  installs are distinct from shared work data; no Engine home or credentials. Team and service
  profiles omit the shell entirely ([§6.2](../spec/06-hermes-lifecycle.md#62-pod-composition), ADR-0025).
  Verify a package install cannot alter Engine imports; reject it on multi-caller pods.

## Alternatives and consequences

Embedding an upstream personal agent would couple recovery and permissions to its
internal control flow. Two engines would double the policy and replay test matrix.
We own tool dispatch, context management, provider conformance and regression tests;
provider protocols stay behind the gateway. The Runtime API remains versioned for
rolling upgrades, not for loading alternative engines.

## Verification

Drop the cache and replace the pod during an approval and a job wait. Each resumes
from hub state once, without replaying a confirmed effect. Compact the prompt and
verify full results remain accessible only under current ACLs, the audit stays
unchanged and budget use cannot reset. Reject an unconfigured model, an executable
skill and a workspace attempt to override trusted configuration. Re-run engine
probes and contract tests for every release candidate; an unverified build cannot ship.