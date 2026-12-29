//// This module contains the code to run the sql queries defined in
//// `./src/usage/erase_proposals/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `lock_proposal` query
/// defined in `./src/usage/erase_proposals/sql/lock_proposal.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockProposalRow {
  LockProposalRow(found: Int)
}

/// Holds the record of a proposal while its answer is saved, so an erasure waits.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_proposal(
  db: pog.Connection,
  request_id: String,
) -> Result(pog.Returned(LockProposalRow), pog.QueryError) {
  let decoder = {
    use found <- decode.field(0, decode.int)
    decode.success(LockProposalRow(found:))
  }

  "-- Holds the record of a proposal while its answer is saved, so an erasure waits.
select 1 as found
from usage.model_operation
where purpose in ('proposal', 'curator') and request_id = $1
for share;
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `quiet_proposals` query
/// defined in `./src/usage/erase_proposals/sql/quiet_proposals.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type QuietProposalsRow {
  QuietProposalsRow(source: String)
}

/// The conversations whose newest proposal is this many days old.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn quiet_proposals(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(QuietProposalsRow), pog.QueryError) {
  let decoder = {
    use source <- decode.field(0, decode.string)
    decode.success(QuietProposalsRow(source:))
  }

  "-- The conversations whose newest proposal is this many days old.
select source
from usage.model_operation
where purpose = 'proposal'
group by source
having max(created_at) < clock_timestamp() - $1::int * interval '1 day'
order by source
limit 200;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_old_curations` query
/// defined in `./src/usage/erase_proposals/sql/take_old_curations.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeOldCurationsRow {
  TakeOldCurationsRow(request_id: String)
}

/// Forgets the oldest requests of the curator of skills that are this many days
/// old. The charges stay. The next period takes the rest.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_old_curations(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(TakeOldCurationsRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    decode.success(TakeOldCurationsRow(request_id:))
  }

  "-- Forgets the oldest requests of the curator of skills that are this many days
-- old. The charges stay. The next period takes the rest.
delete from usage.model_operation
where purpose = 'curator'
  and request_id in (
    select request_id from usage.model_operation
    where purpose = 'curator'
      and created_at < clock_timestamp() - $1::int * interval '1 day'
    order by created_at, request_id
    limit 200
  )
returning request_id;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_proposals` query
/// defined in `./src/usage/erase_proposals/sql/take_proposals.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeProposalsRow {
  TakeProposalsRow(request_id: String)
}

/// Forgets the proposals of a person or of these conversations, and says which
/// requests they were. The charges stay.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_proposals(
  db: pog.Connection,
  arg_1: String,
  arg_2: List(String),
) -> Result(pog.Returned(TakeProposalsRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    decode.success(TakeProposalsRow(request_id:))
  }

  "-- Forgets the proposals of a person or of these conversations, and says which
-- requests they were. The charges stay.
delete from usage.model_operation
where purpose in ('proposal', 'curator') and (scope = $1 or source = any($2::text[]))
returning request_id;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
