//// This module contains the code to run the sql queries defined in
//// `./src/people/expect_person/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `expect_person` query
/// defined in `./src/people/expect_person/sql/expect_person.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ExpectPersonRow {
  ExpectPersonRow(id: String, disabled: Bool, admitted: Bool)
}

/// A person whom a company directory names, let in before they sign in. One who
/// is here already is locked and left as they are.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn expect_person(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(ExpectPersonRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use disabled <- decode.field(1, decode.bool)
    use admitted <- decode.field(2, decode.bool)
    decode.success(ExpectPersonRow(id:, disabled:, admitted:))
  }

  "-- A person whom a company directory names, let in before they sign in. One who
-- is here already is locked and left as they are.
insert into people.person (id, issuer, subject, name, admitted_at)
values ($1, $2, $3, $4, clock_timestamp())
on conflict (issuer, subject) do update set subject = excluded.subject
returning
  id,
  disabled_at is not null as disabled,
  admitted_at is not null as admitted;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_expected` query
/// defined in `./src/people/expect_person/sql/find_expected.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindExpectedRow {
  FindExpectedRow(id: String, subject: String, disabled: Bool, admitted: Bool)
}

/// The people of these subjects who are here already. Nobody is locked.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_expected(
  db: pog.Connection,
  issuer: String,
  arg_2: List(String),
) -> Result(pog.Returned(FindExpectedRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use subject <- decode.field(1, decode.string)
    use disabled <- decode.field(2, decode.bool)
    use admitted <- decode.field(3, decode.bool)
    decode.success(FindExpectedRow(id:, subject:, disabled:, admitted:))
  }

  "-- The people of these subjects who are here already. Nobody is locked.
select
  id,
  subject,
  disabled_at is not null as disabled,
  admitted_at is not null as admitted
from people.person
where issuer = $1 and subject = any($2::text[]);
"
  |> pog.query
  |> pog.parameter(pog.text(issuer))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
