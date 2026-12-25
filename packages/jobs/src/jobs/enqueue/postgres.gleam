//// PostgreSQL adapter: inserts through the connection of a transaction.

import ffi
import gleam/result
import jobs/domain.{type NewJob, type Stored, Added, AlreadyThere}
import jobs/enqueue/sql
import jobs/failure
import jobs/ports.{type JobInserter, type StoreError, JobInserter}
import pog

/// The job is there only after the caller commits.
pub fn inserter(transaction: pog.Connection) -> JobInserter {
  JobInserter(insert: insert(transaction, _))
}

fn insert(tx: pog.Connection, job: NewJob) -> Result(Stored, StoreError) {
  let queue = domain.queue(job)
  let key = domain.key(job)
  use added <- result.try(
    sql.insert_job(
      tx,
      queue,
      ffi.queue_worker,
      key,
      domain.payload(job),
      domain.attempts(job),
    )
    |> failure.typed,
  )
  case added.rows {
    [_, ..] -> Ok(Added)
    [] -> {
      use found <- result.try(sql.find_job(tx, queue, key) |> failure.typed)
      case found.rows {
        [row] -> Ok(AlreadyThere(row.payload))
        _ -> Error(ports.StoreDefect("a taken key has no job"))
      }
    }
  }
}
