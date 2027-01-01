//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/pass/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `keep` query
/// defined in `./src/mattermost/pass/sql/keep.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type KeepRow {
  KeepRow(holder: String)
}

/// Runs the lease from now again, while nobody else has taken it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep(
  db: pog.Connection,
  holder: String,
  arg_2: Int,
) -> Result(pog.Returned(KeepRow), pog.QueryError) {
  let decoder = {
    use holder <- decode.field(0, decode.string)
    decode.success(KeepRow(holder:))
  }

  "-- Runs the lease from now again, while nobody else has taken it.
update mattermost.pass
set until = clock_timestamp() + make_interval(secs => $2::int / 1000.0)
where holder = $1
returning holder;
"
  |> pog.query
  |> pog.parameter(pog.text(holder))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `leave` query
/// defined in `./src/mattermost/pass/sql/leave.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn leave(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from mattermost.pass where holder = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take` query
/// defined in `./src/mattermost/pass/sql/take.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeRow {
  TakeRow(holder: String)
}

/// Takes the pass over a chat for `$2` milliseconds, unless another hub holds it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
  arg_3: String,
) -> Result(pog.Returned(TakeRow), pog.QueryError) {
  let decoder = {
    use holder <- decode.field(0, decode.string)
    decode.success(TakeRow(holder:))
  }

  "-- Takes the pass over a chat for `$2` milliseconds, unless another hub holds it.
insert into mattermost.pass as held (surface, holder, until)
values (
  $3, $1, clock_timestamp() + make_interval(secs => $2::int / 1000.0))
on conflict (surface)
do update set holder = excluded.holder, until = excluded.until
where held.holder = excluded.holder or held.until < clock_timestamp()
returning holder;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
