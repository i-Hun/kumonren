# Quarantine a faulty agent

A company administrator or operator can stop one written agent without deleting it. Use its registry scope and name, not a version, team name alone, card assignee or conversation name. Publishing another version, moving a label or retiring does not lift quarantine. The same name in another scope is a different agent.

## Stop and check

Use the [public API](../openapi.json) as a signed-in administrator or operator. Browser writes require the session's `x-form-key`. A local bearer token works only if the local user is an administrator. Program keys cannot operate quarantine.

1. Read `GET /api/v1/agent-quarantine?scope=team%2Fsales&name=reports`. The first revision is `0`. A missing or unpublished agent returns `404`.
2. Send `POST /api/v1/agent-quarantine` with `Content-Type: application/json` and the current revision:

   ```json
   {"scope":"team/sales","name":"reports","revision":0,"reason":"Sent incorrect sales totals; incident 42"}
   ```

3. Check that `quarantined` is true. If the answer is lost, repeat exactly or read the status again. On `409 quarantine_conflict`, read the latest decision before acting. A failed request is not confirmation of containment.
4. Poll the same GET. `pending_stops` counts turns still awaiting Stop confirmation or closure. `cancelled` counts withdrawn unread messages and expired pending consultations, not turns or schedules. The hub closes unclaimed turns and turns whose engines fall silent after their leases expire, in batches, including after a restart. A sandbox can remain reserved during the Stop grace period.

A committed quarantine refuses new messages, queued claims and retries. It requests Stop for existing turns of that agent. It also pauses triggers addressed to its conversations and cancels pending runs and wakes. A board card or delegated part that tries to start with the quarantined agent is blocked. A generic board assignment alone does not identify a written agent. A base turn already running before the conversation chose the agent can finish.

A split reserves each part before it creates cards. Quarantine blocks that first attempt even when recovery runs after release. For `ask_agent`, quarantine expires unanswered questions to the target and signals the local model caller to stop. The parent agent can continue. These requests do not have separate turns and are not counted in `pending_stops`.

**Stop cannot undo a dispatch.** `dispatched_effects: "not_recalled"` means an earlier tool call, command, model request or delivery may still complete or incur charges. Even zero pending stops is not evidence these had no effect. Check the turn journal, usage and the receiving systems before retrying anything.

## Release

After review, send `POST /api/v1/agent-quarantine/release` with the same fields, the latest revision and a reason for release. Check that `quarantined` is false. Release allows new requests; it does not withdraw Stop, replay cancelled work or resume paused triggers. A scheduled card or running goal already bound to that agent stays fenced even if the worker missed the entire quarantine. The worker blocks the attempt when it next tries to send. Review blocked tasks and schedules individually before starting fresh work.

The latest decision includes `actor`, `reason` and `revision`. Both actions retain the administrator and reason in the decision history. The action log identifies the scope, name and revision. Reasons must be nonblank and at most 500 Unicode code points. Do not include secrets.
