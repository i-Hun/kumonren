//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/restore_access/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `current_shares` query
/// defined in `./src/skill_hub/restore_access/sql/current_shares.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CurrentSharesRow {
  CurrentSharesRow(
    scope: Option(String),
    name: Option(String),
    with_scope: Option(String),
  )
}

/// Every skill that is shared now, and with whom.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn current_shares(
  db: pog.Connection,
) -> Result(pog.Returned(CurrentSharesRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.optional(decode.string))
    use name <- decode.field(1, decode.optional(decode.string))
    use with_scope <- decode.field(2, decode.optional(decode.string))
    decode.success(CurrentSharesRow(scope:, name:, with_scope:))
  }

  "-- Every skill that is shared now, and with whom.
select scope, name, with_scope
from skill_hub.shared
order by scope, name, with_scope;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Takes back every share that is not among the kept ones.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn limit_shares(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(String),
  arg_3: List(String),
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Takes back every share that is not among the kept ones.
insert into skill_hub.access (scope, name, with_scope, change, given, changed_by)
select a.scope, a.name, a.with_scope, a.change + 1, false, $4::text
from skill_hub.access a
where a.given
  and not exists (
    select 1
    from skill_hub.access later
    where later.scope = a.scope and later.name = a.name
      and later.with_scope = a.with_scope and later.change > a.change
  )
  and not exists (
    select 1
    from unnest($1::text[], $2::text[], $3::text[]) as k(scope, name, with_scope)
    where k.scope = a.scope and k.name = a.name and k.with_scope = a.with_scope
  );
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
