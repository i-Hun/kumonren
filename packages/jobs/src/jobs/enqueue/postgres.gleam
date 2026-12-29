//// PostgreSQL adapter: inserts through the connection of a transaction.

import ffi
import gleam/result
import jobs/domain.{type NewJob, type Stored, Added, AlreadyThere}
import jobs/enqueue/sql
import jobs/failure
import jobs/ports.{type JobInserter, type StoreError, JobInserter}
import pog
import storage

/// The job is there only after the caller commits.
pub fn inserter(transaction: pog.Connection) -> JobInserter {
  JobInserter(insert: insert(transaction, _))
}

fn insert(
  transaction: pog.Connection,
  job: NewJob,
) -> Result(Stored, StoreError) {
  let queue = domain.queue(job)
  let key = domain.key(job)
  use added <- result.try(
    storage.write(transaction, sql.insert_job(
      _,
      queue,
      ffi.queue_worker,
      key,
      domain.payload(job),
      domain.attempts(job),
    ))
    |> failure.typed,
  )
  case added.rows {
    [_, ..] -> Ok(Added)
    [] -> {
      use found <- result.try(
        sql.find_job(transaction, queue, key) |> failure.typed,
      )
      case found.rows {
        [row] -> Ok(AlreadyThere(row.payload))
        _ -> Error(ports.StoreDefect("a taken key has no job"))
      }
    }
  }
}
