//// This module contains the code to run the sql queries defined in
//// `./src/delegation/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A part of a split that was added in this transaction.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_part(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: String,
  arg_4: String,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A part of a split that was added in this transaction.
insert into delegation.part (
  lead_turn_id,
  position,
  task_id,
  session_id,
  title
)
values ($1, $2, $3, $4, $5);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// One split for one turn. The same turn at the same moment waits here and then
/// inserts nothing; the caller compares it with the stored row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_split(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- One split for one turn. The same turn at the same moment waits here and then
-- inserts nothing; the caller compares it with the stored row.
insert into delegation.split (
  lead_turn_id,
  lead_session_id,
  person,
  team,
  digest,
  lead_agent,
  deadline
)
values (
  $1, $2, $3, $4, $5, $6,
  clock_timestamp() + $7::int * interval '1 second'
)
on conflict (lead_turn_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.int(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `close_split` query
/// defined in `./src/delegation/sql/close_split.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn close_split(
  db: pog.Connection,
  lead_turn_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update delegation.split
set closed_at = clock_timestamp()
where lead_turn_id = $1 and closed_at is null;
"
  |> pog.query
  |> pog.parameter(pog.text(lead_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The titles of the parts that these conversations made or were.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_titles(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The titles of the parts that these conversations made or were.
update delegation.part p
set title = ''
from delegation.split s
where s.lead_turn_id = p.lead_turn_id
  and (s.lead_session_id = any($1::text[]) or p.session_id = any($1::text[]));
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `open_splits` query
/// defined in `./src/delegation/sql/open_splits.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OpenSplitsRow {
  OpenSplitsRow(lead_turn_id: String)
}

/// Runs the `open_splits` query
/// defined in `./src/delegation/sql/open_splits.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn open_splits(
  db: pog.Connection,
) -> Result(pog.Returned(OpenSplitsRow), pog.QueryError) {
  let decoder = {
    use lead_turn_id <- decode.field(0, decode.string)
    decode.success(OpenSplitsRow(lead_turn_id:))
  }

  "select lead_turn_id
from delegation.split
where closed_at is null
order by deadline
limit 200;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `parts_of_leads` query
/// defined in `./src/delegation/sql/parts_of_leads.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PartsOfLeadsRow {
  PartsOfLeadsRow(task_id: String, session_id: String)
}

/// The parts that the turns of these conversations made.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn parts_of_leads(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(PartsOfLeadsRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use session_id <- decode.field(1, decode.string)
    decode.success(PartsOfLeadsRow(task_id:, session_id:))
  }

  "-- The parts that the turns of these conversations made.
select p.task_id, p.session_id
from delegation.part p
join delegation.split s on s.lead_turn_id = p.lead_turn_id
where s.lead_session_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_parts` query
/// defined in `./src/delegation/sql/read_parts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadPartsRow {
  ReadPartsRow(
    position: Int,
    task_id: String,
    session_id: String,
    title: String,
  )
}

/// Runs the `read_parts` query
/// defined in `./src/delegation/sql/read_parts.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_parts(
  db: pog.Connection,
  lead_turn_id: String,
) -> Result(pog.Returned(ReadPartsRow), pog.QueryError) {
  let decoder = {
    use position <- decode.field(0, decode.int)
    use task_id <- decode.field(1, decode.string)
    use session_id <- decode.field(2, decode.string)
    use title <- decode.field(3, decode.string)
    decode.success(ReadPartsRow(position:, task_id:, session_id:, title:))
  }

  "select position, task_id, session_id, title
from delegation.part
where lead_turn_id = $1
order by position;
"
  |> pog.query
  |> pog.parameter(pog.text(lead_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_split` query
/// defined in `./src/delegation/sql/read_split.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadSplitRow {
  ReadSplitRow(
    lead_turn_id: String,
    lead_session_id: String,
    person: String,
    team: String,
    digest: String,
    lead_agent: String,
    deadline: String,
    expired: Bool,
    closed: Bool,
  )
}

/// The deadline is in RFC 3339. A closed split expired only if it was closed
/// after its deadline, so what was read once stays true.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_split(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadSplitRow), pog.QueryError) {
  let decoder = {
    use lead_turn_id <- decode.field(0, decode.string)
    use lead_session_id <- decode.field(1, decode.string)
    use person <- decode.field(2, decode.string)
    use team <- decode.field(3, decode.string)
    use digest <- decode.field(4, decode.string)
    use lead_agent <- decode.field(5, decode.string)
    use deadline <- decode.field(6, decode.string)
    use expired <- decode.field(7, decode.bool)
    use closed <- decode.field(8, decode.bool)
    decode.success(ReadSplitRow(
      lead_turn_id:,
      lead_session_id:,
      person:,
      team:,
      digest:,
      lead_agent:,
      deadline:,
      expired:,
      closed:,
    ))
  }

  "-- The deadline is in RFC 3339. A closed split expired only if it was closed
-- after its deadline, so what was read once stays true.
select
  lead_turn_id,
  lead_session_id,
  person,
  team,
  digest,
  lead_agent,
  to_char(deadline at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
    as deadline,
  coalesce(closed_at, clock_timestamp()) >= deadline as expired,
  closed_at is not null as closed
from delegation.split
where lead_turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `split_of_part` query
/// defined in `./src/delegation/sql/split_of_part.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SplitOfPartRow {
  SplitOfPartRow(lead_turn_id: String)
}

/// Runs the `split_of_part` query
/// defined in `./src/delegation/sql/split_of_part.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn split_of_part(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(SplitOfPartRow), pog.QueryError) {
  let decoder = {
    use lead_turn_id <- decode.field(0, decode.string)
    decode.success(SplitOfPartRow(lead_turn_id:))
  }

  "select lead_turn_id
from delegation.part
where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
