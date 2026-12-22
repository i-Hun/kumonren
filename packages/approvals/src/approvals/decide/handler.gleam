//// Slice: store the answer of one person.

import approvals/domain
import approvals/ports
import gleam/result

pub type Command {
  Command(
    request_id: String,
    person: String,
    action_digest: String,
    decision: domain.Decision,
  )
}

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
