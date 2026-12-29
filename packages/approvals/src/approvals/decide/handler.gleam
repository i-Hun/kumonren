//// Slice: store the answer of one person.

import approvals/domain
import approvals/ports
import gleam/result

/// `action_digest` is the action that the person saw, not the one that is
/// stored.
pub type Command {
  Command(
    request_id: String,
    person: String,
    action_digest: String,
    decision: domain.Decision,
  )
}

/// The first valid answer counts. The same person may repeat it.
pub fn handle(
  store: ports.Store,
  command: Command,
) -> Result(domain.Step, ports.StoreError) {
  use answer <- result.try(
    domain.answer(
      request_id: command.request_id,
      person: command.person,
      action_digest: command.action_digest,
      decision: command.decision,
    )
    |> result.map_error(ports.Refused),
  )
  store.decide(answer)
}
