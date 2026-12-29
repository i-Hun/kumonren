//// This module contains the code to run the sql queries defined in
//// `./src/webhooks/drop_old/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Notices are tried for a day, and a program can read them until they are `$1`
/// seconds old.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_old(
  db: pog.Connection,
  arg_1: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Notices are tried for a day, and a program can read them until they are `$1`
-- seconds old.
delete from webhooks.notice
where created_at < now() - make_interval(secs => $1);
"
  |> pog.query
  |> pog.parameter(pog.float(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
