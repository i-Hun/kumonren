//// This module contains the code to run the sql queries defined in
//// `./src/people/import_person/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_person` query
/// defined in `./src/people/import_person/sql/find_person.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindPersonRow {
  FindPersonRow(id: String, disabled: Bool)
}

/// Runs the `find_person` query
/// defined in `./src/people/import_person/sql/find_person.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_person(
  db: pog.Connection,
  issuer: String,
  arg_2: String,
) -> Result(pog.Returned(FindPersonRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use disabled <- decode.field(1, decode.bool)
    decode.success(FindPersonRow(id:, disabled:))
  }

  "select id, disabled_at is not null as disabled
from people.person
where issuer = $1 and subject = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(issuer))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A person whom another platform knew. They are not let in ($5 is whether that
/// platform had shut them out): the sign-in decides that, as for anybody new.
/// Someone who is here already stays as they are.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_person(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: Bool,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A person whom another platform knew. They are not let in ($5 is whether that
-- platform had shut them out): the sign-in decides that, as for anybody new.
-- Someone who is here already stays as they are.
insert into people.person (id, issuer, subject, name, admitted_at, disabled_at)
values ($1, $2, $3, $4, null, case when $5 then clock_timestamp() end)
on conflict (issuer, subject) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.bool(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
