//// PostgreSQL adapter: one statement takes one job, `skip locked` keeps two
//// workers apart.

import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import jobs/claim/sql
import jobs/domain.{type Claim, Claim}
import jobs/failure
import jobs/ports.{type StoreError}
import pog

pub fn claim(
  db: pog.Connection,
  queue: String,
  lease_seconds: Int,
) -> Result(Option(Claim), StoreError) {
  use _ <- result.try(sql.close_exhausted(db, queue) |> failure.typed)
  use taken <- result.map(
    sql.claim_job(db, queue, int.to_float(lease_seconds)) |> failure.typed,
  )
  case taken.rows {
    [] -> None
    [row, ..] ->
      Some(Claim(
        queue:,
        key: row.job_key,
        payload: row.payload,
        attempt: row.attempt,
        attempts: row.attempt_limit,
      ))
  }
}
