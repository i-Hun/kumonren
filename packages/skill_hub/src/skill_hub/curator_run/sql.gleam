//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/curator_run/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A policy change did not spend a rebuild attempt. Leave its id reusable.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn cancel_rebuild(
  db: pog.Connection,
  id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A policy change did not spend a rebuild attempt. Leave its id reusable.
delete from skill_hub.curator_run
where id = $1 and kind = 'rebuild' and state = 'running';"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `count_failed` query
/// defined in `./src/skill_hub/curator_run/sql/count_failed.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CountFailedRow {
  CountFailedRow(failed: Int)
}

/// The failed rebuilds of one version of one skill. One that a review rejected
/// ends the attempts.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_failed(
  db: pog.Connection,
  scope: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(CountFailedRow), pog.QueryError) {
  let decoder = {
    use failed <- decode.field(0, decode.int)
    decode.success(CountFailedRow(failed:))
  }

  "-- The failed rebuilds of one version of one skill. One that a review rejected
-- ends the attempts.
select coalesce(
    sum(case when report ->> 'error' = 'rejected' then 1000 else 1 end),
    0
  )::bigint as failed
from skill_hub.curator_run
where scope = $1 and kind = 'rebuild' and state = 'failed'
  and skills[1] = $2
  and changes -> 0 ->> 'before' = $3::text;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_merge_review` query
/// defined in `./src/skill_hub/curator_run/sql/find_merge_review.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindMergeReviewRow {
  FindMergeReviewRow(stale: Bool, changes: String)
}

/// The target is the first change; metadata-only proposals have no version.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_merge_review(
  db: pog.Connection,
  scope: String,
  arg_2: String,
  arg_3: Int,
  arg_4: String,
) -> Result(pog.Returned(FindMergeReviewRow), pog.QueryError) {
  let decoder = {
    use stale <- decode.field(0, decode.bool)
    use changes <- decode.field(1, decode.string)
    decode.success(FindMergeReviewRow(stale:, changes:))
  }

  "-- The target is the first change; metadata-only proposals have no version.
select state = 'failed' as stale, changes::text as changes
from skill_hub.curator_run
where scope = $1 and kind = 'merge'
  and (state = 'proposed' or (state = 'failed' and report ->> 'error' = $4))
  and changes -> 0 ->> 'skill' = $2
  and changes -> 0 -> 'after' = to_jsonb($3::bigint);
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_run` query
/// defined in `./src/skill_hub/curator_run/sql/find_run.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindRunRow {
  FindRunRow(
    id: String,
    scope: String,
    kind: String,
    skills: List(String),
    state: String,
    report: String,
    changes: String,
    model: String,
    started_at: Timestamp,
  )
}

/// Runs the `find_run` query
/// defined in `./src/skill_hub/curator_run/sql/find_run.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_run(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindRunRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use scope <- decode.field(1, decode.string)
    use kind <- decode.field(2, decode.string)
    use skills <- decode.field(3, decode.list(decode.string))
    use state <- decode.field(4, decode.string)
    use report <- decode.field(5, decode.string)
    use changes <- decode.field(6, decode.string)
    use model <- decode.field(7, decode.string)
    use started_at <- decode.field(8, pog.timestamp_decoder())
    decode.success(FindRunRow(
      id:,
      scope:,
      kind:,
      skills:,
      state:,
      report:,
      changes:,
      model:,
      started_at:,
    ))
  }

  "select id, scope, kind, skills, state,
  report::text as report,
  changes::text as changes,
  model,
  started_at at time zone 'utc' as started_at
from skill_hub.curator_run
where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `finish_run` query
/// defined in `./src/skill_hub/curator_run/sql/finish_run.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn finish_run(
  db: pog.Connection,
  id: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update skill_hub.curator_run
set state = $2,
  report = $3::text::jsonb,
  changes = $4::text::jsonb,
  finished_at = clock_timestamp(),
  undone_at = case when $2 = 'undone' then clock_timestamp() else undone_at end
where id = $1 and state = $5;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_proposed` query
/// defined in `./src/skill_hub/curator_run/sql/list_proposed.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListProposedRow {
  ListProposedRow(
    id: String,
    scope: String,
    kind: String,
    skills: List(String),
    state: String,
    report: String,
    changes: String,
    model: String,
    started_at: Timestamp,
  )
}

/// Runs the `list_proposed` query
/// defined in `./src/skill_hub/curator_run/sql/list_proposed.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_proposed(
  db: pog.Connection,
  scope: String,
) -> Result(pog.Returned(ListProposedRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use scope <- decode.field(1, decode.string)
    use kind <- decode.field(2, decode.string)
    use skills <- decode.field(3, decode.list(decode.string))
    use state <- decode.field(4, decode.string)
    use report <- decode.field(5, decode.string)
    use changes <- decode.field(6, decode.string)
    use model <- decode.field(7, decode.string)
    use started_at <- decode.field(8, pog.timestamp_decoder())
    decode.success(ListProposedRow(
      id:,
      scope:,
      kind:,
      skills:,
      state:,
      report:,
      changes:,
      model:,
      started_at:,
    ))
  }

  "select id, scope, kind, skills, state,
  report::text as report,
  changes::text as changes,
  model,
  started_at at time zone 'utc' as started_at
from skill_hub.curator_run
where scope = $1 and state = 'proposed'
order by started_at, id;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_runs` query
/// defined in `./src/skill_hub/curator_run/sql/list_runs.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListRunsRow {
  ListRunsRow(
    id: String,
    scope: String,
    kind: String,
    skills: List(String),
    state: String,
    report: String,
    changes: String,
    model: String,
    started_at: Timestamp,
  )
}

/// The newest first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_runs(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: Int,
) -> Result(pog.Returned(ListRunsRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use scope <- decode.field(1, decode.string)
    use kind <- decode.field(2, decode.string)
    use skills <- decode.field(3, decode.list(decode.string))
    use state <- decode.field(4, decode.string)
    use report <- decode.field(5, decode.string)
    use changes <- decode.field(6, decode.string)
    use model <- decode.field(7, decode.string)
    use started_at <- decode.field(8, pog.timestamp_decoder())
    decode.success(ListRunsRow(
      id:,
      scope:,
      kind:,
      skills:,
      state:,
      report:,
      changes:,
      model:,
      started_at:,
    ))
  }

  "-- The newest first.
select id, scope, kind, skills, state,
  report::text as report,
  changes::text as changes,
  model,
  started_at at time zone 'utc' as started_at
from skill_hub.curator_run
where scope = any($1::text[])
order by started_at desc, id
limit $2;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Writes nothing for an id that is taken, or while another rebuild of the skill
/// runs or waits for review.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn start_run(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: List(String),
  arg_5: String,
  arg_6: String,
  arg_7: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Writes nothing for an id that is taken, or while another rebuild of the skill
-- runs or waits for review.
insert into skill_hub.curator_run (
  id, scope, kind, skills, state, report, changes, model
)
values ($1, $2, $3, $4, 'running', $5::text::jsonb, $6::text::jsonb, $7)
on conflict do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
