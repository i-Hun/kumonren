//// The last run and the removal of finished jobs on a real PostgreSQL.
//// `DATABASE_URL` must point at a disposable database with every migration
//// applied.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/option.{None, Some}
import jobs
import pog
import storage

pub fn a_finished_job_is_reported_and_then_forgotten_test() -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("finished_test"), url, 1)
  let assert Ok(started) = pog.start(config)
  let database = started.data
  let queue = "f-" <> int.to_string(int.random(1_000_000_000))
  assert jobs.last_run(database, queue:) == Ok(None)
  assert jobs.enqueue(database, queue:, key: "k", payload: "", attempts: 1)
    == Ok(jobs.Enqueued)
  let assert Ok(_) =
    pog.query(
      "update jobs.oban_jobs set state = 'completed', attempt = 1,
       attempted_at = now() - interval '2 hours',
       completed_at = now() - interval '2 hours' where queue = $1",
    )
    |> pog.parameter(pog.text(queue))
    |> pog.execute(database)
  let assert Ok(Some(run)) = jobs.last_run(database, queue:)
  assert run.state == "completed"
  assert run.last_error == None
  let assert Ok(_) = jobs.drop_finished(database, older_than_seconds: 86_400)
  let assert Ok(Some(_)) = jobs.last_run(database, queue:)
  let assert Ok(dropped) =
    jobs.drop_finished(database, older_than_seconds: 3600)
  assert dropped >= 1
  assert jobs.last_run(database, queue:) == Ok(None)
}
