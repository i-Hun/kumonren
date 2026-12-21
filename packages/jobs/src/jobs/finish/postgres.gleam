//// PostgreSQL adapter: every write names the attempt that holds the job.

import gleam/int
import gleam/result
import jobs/domain.{type Claim, type Ending, Close, Failed, Postpone, Succeeded}
import jobs/failure
import jobs/finish/sql
import jobs/ports.{type StoreError}
import pog

pub fn finish(
  db: pog.Connection,
  claim: Claim,
  ending: Ending,
) -> Result(Bool, StoreError) {
  let domain.Claim(queue:, key:, attempt:, ..) = claim
  case ending {
    Close(state:, error:) ->
      sql.close_job(db, queue, key, attempt, state_name(state), error)
      |> failure.typed
      |> result.map(fn(closed) { closed.rows != [] })
    Postpone(seconds:, error:) ->
      sql.postpone_job(db, queue, key, attempt, int.to_float(seconds), error)
      |> failure.typed
      |> result.map(fn(postponed) { postponed.rows != [] })
  }
}

fn state_name(state: domain.State) -> String {
  case state {
    Succeeded -> "done"
    Failed -> "failed"
  }
}
