//// Slice: the owner unblocks, accepts or returns an attempt.

import gleam/result
import tasks/domain
import tasks/ports

pub fn handle(
  store: ports.Store,
  attempt: domain.Attempt,
  answer: domain.Answer,
) -> Result(domain.Step, ports.StoreError) {
  use _ <- result.try(
    domain.check_attempt(attempt) |> result.map_error(ports.Refused),
  )
  store.answer(attempt, answer)
}
