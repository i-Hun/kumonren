//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/decide_proposal/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The rules decided already; the condition only protects the row from a defect
/// in them.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn decline_proposal(
  db: pog.Connection,
  id: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The rules decided already; the condition only protects the row from a defect
-- in them.
update skill_hub.proposal
set answer = $2, decided_by = $3, decided_at = clock_timestamp()
where id = $1 and decided_by is null;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_proposal` query
/// defined in `./src/skill_hub/decide_proposal/sql/lock_proposal.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockProposalRow {
  LockProposalRow(id: String)
}

/// Two decisions about one proposal wait here for each other. For anyone but
/// the owner of the skill there is no row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_proposal(
  db: pog.Connection,
  id: String,
  arg_2: List(String),
) -> Result(pog.Returned(LockProposalRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(LockProposalRow(id:))
  }

  "-- Two decisions about one proposal wait here for each other. For anyone but
-- the owner of the skill there is no row.
select id
from skill_hub.proposal
where id = $1 and scope = any($2)
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The rules decided already; the condition only protects the row from a defect
/// in them.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_proposal(
  db: pog.Connection,
  id: String,
  arg_2: Int,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The rules decided already; the condition only protects the row from a defect
-- in them.
update skill_hub.proposal
set version = $2, decided_by = $3, decided_at = clock_timestamp()
where id = $1 and decided_by is null;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
