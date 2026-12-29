//// This module contains the code to run the sql queries defined in
//// `./src/sessions/select_model/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `bind_model` query
/// defined in `./src/sessions/select_model/sql/bind_model.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type BindModelRow {
  BindModelRow(model_name: String)
}

/// Read the winner after waiting for another transaction, not from the
/// snapshot taken before the wait. Do not rewrite an already bound row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn bind_model(
  db: pog.Connection,
  session_id: String,
  model_name: String,
) -> Result(pog.Returned(BindModelRow), pog.QueryError) {
  let decoder = {
    use model_name <- decode.field(0, decode.string)
    decode.success(BindModelRow(model_name:))
  }

  "-- Read the winner after waiting for another transaction, not from the
-- snapshot taken before the wait. Do not rewrite an already bound row.
with locked as (
  select model_name from sessions.session where session_id = $1 for update
), bound as (
  update sessions.session set model_name = $2
  where session_id = $1 and exists (select 1 from locked where model_name is null)
  returning model_name
)
select model_name from bound
union all
select model_name from locked where model_name is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(model_name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `session_model` query
/// defined in `./src/sessions/select_model/sql/session_model.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SessionModelRow {
  SessionModelRow(model_name: Option(String))
}

/// Runs the `session_model` query
/// defined in `./src/sessions/select_model/sql/session_model.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn session_model(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(SessionModelRow), pog.QueryError) {
  let decoder = {
    use model_name <- decode.field(0, decode.optional(decode.string))
    decode.success(SessionModelRow(model_name:))
  }

  "select model_name from sessions.session where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
