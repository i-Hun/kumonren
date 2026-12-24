//// This module contains the code to run the sql queries defined in
//// `./src/jobs/read_last/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `last_run` query
/// defined in `./src/jobs/read_last/sql/last_run.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LastRunRow {
  LastRunRow(
    key: String,
    state: String,
    attempt: Int,
    attempted_at: String,
    last_error: String,
  )
}

/// The newest job of a queue that was attempted, and the newest error of the
/// queue, which may be of an older job.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn last_run(
  db: pog.Connection,
  e_queue: String,
) -> Result(pog.Returned(LastRunRow), pog.QueryError) {
  let decoder = {
    use key <- decode.field(0, decode.string)
    use state <- decode.field(1, decode.string)
    use attempt <- decode.field(2, decode.int)
    use attempted_at <- decode.field(3, decode.string)
    use last_error <- decode.field(4, decode.string)
    decode.success(LastRunRow(
      key:,
      state:,
      attempt:,
      attempted_at:,
      last_error:,
    ))
  }

  "-- The newest job of a queue that was attempted, and the newest error of the
-- queue, which may be of an older job.
select
  (j.args ->> 'key')::text as key,
  j.state::text as state,
  j.attempt,
  to_char(j.attempted_at, 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') as attempted_at,
  coalesce((
    select
      to_char(
        (e.errors[array_upper(e.errors, 1)] ->> 'at')::timestamptz
          at time zone 'UTC',
        'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\" '
      ) || (e.errors[array_upper(e.errors, 1)] ->> 'error')
    from jobs.oban_jobs as e
    where e.queue = $1 and cardinality(e.errors) > 0
    order by e.id desc
    limit 1
  ), '') as last_error
from jobs.oban_jobs as j
where j.queue = $1 and j.attempt > 0
order by j.id desc
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(e_queue))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
