//// Slice: store the answer of one person.

import approvals/decide/postgres
import approvals/domain
import approvals/ports
import approvals/store.{type Store}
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
  store: Store,
  command: Command,
) -> Result(domain.Step, ports.StoreError) {
  use answer <- result.try(checked(command) |> result.map_error(ports.Refused))
  case store {
    store.Deciding(transaction) -> postgres.within(transaction, answer)
    store.Reviewing(transaction, proof) ->
      postgres.reviewed(transaction, answer, proof)
    store.Pooled(database) | store.Requesting(database, _) ->
      postgres.decide(database, answer)
  }
}

pub fn checked(command: Command) -> Result(domain.Answer, domain.Refusal) {
  domain.answer(
    request_id: command.request_id,
    person: command.person,
    action_digest: command.action_digest,
    decision: command.decision,
  )
}
