//// This module contains the code to run the sql queries defined in
//// `./src/browser/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `all_logins` query
/// defined in `./src/browser/sql/all_logins.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AllLoginsRow {
  AllLoginsRow(
    person_id: String,
    origin: String,
    username: String,
    sealed: BitArray,
  )
}

/// Runs the `all_logins` query
/// defined in `./src/browser/sql/all_logins.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn all_logins(
  db: pog.Connection,
) -> Result(pog.Returned(AllLoginsRow), pog.QueryError) {
  let decoder = {
    use person_id <- decode.field(0, decode.string)
    use origin <- decode.field(1, decode.string)
    use username <- decode.field(2, decode.string)
    use sealed <- decode.field(3, decode.bit_array)
    decode.success(AllLoginsRow(person_id:, origin:, username:, sealed:))
  }

  "select person_id, origin, username, sealed from browser.login order by person_id, origin
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `delete_login` query
/// defined in `./src/browser/sql/delete_login.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_login(
  db: pog.Connection,
  person_id: String,
  origin: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from browser.login where person_id = $1 and origin = $2
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.parameter(pog.text(origin))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_login` query
/// defined in `./src/browser/sql/find_login.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindLoginRow {
  FindLoginRow(
    person_id: String,
    origin: String,
    username: String,
    sealed: BitArray,
  )
}

/// Runs the `find_login` query
/// defined in `./src/browser/sql/find_login.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_login(
  db: pog.Connection,
  person_id: String,
  origin: String,
) -> Result(pog.Returned(FindLoginRow), pog.QueryError) {
  let decoder = {
    use person_id <- decode.field(0, decode.string)
    use origin <- decode.field(1, decode.string)
    use username <- decode.field(2, decode.string)
    use sealed <- decode.field(3, decode.bit_array)
    decode.success(FindLoginRow(person_id:, origin:, username:, sealed:))
  }

  "select person_id, origin, username, sealed from browser.login where person_id = $1 and origin = $2
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.parameter(pog.text(origin))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `forget_all` query
/// defined in `./src/browser/sql/forget_all.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_all(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from browser.login
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `forget_person` query
/// defined in `./src/browser/sql/forget_person.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_person(
  db: pog.Connection,
  person_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from browser.login where person_id = $1
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_logins` query
/// defined in `./src/browser/sql/list_logins.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListLoginsRow {
  ListLoginsRow(origin: String, username: String)
}

/// Runs the `list_logins` query
/// defined in `./src/browser/sql/list_logins.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_logins(
  db: pog.Connection,
  person_id: String,
) -> Result(pog.Returned(ListLoginsRow), pog.QueryError) {
  let decoder = {
    use origin <- decode.field(0, decode.string)
    use username <- decode.field(1, decode.string)
    decode.success(ListLoginsRow(origin:, username:))
  }

  "select origin, username from browser.login where person_id = $1 order by origin
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `replace_sealed` query
/// defined in `./src/browser/sql/replace_sealed.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn replace_sealed(
  db: pog.Connection,
  person_id: String,
  origin: String,
  sealed: BitArray,
  sealed_1: BitArray,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update browser.login set sealed = $4 where person_id = $1 and origin = $2 and sealed = $3
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.parameter(pog.text(origin))
  |> pog.parameter(pog.bytea(sealed))
  |> pog.parameter(pog.bytea(sealed_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `save_login` query
/// defined in `./src/browser/sql/save_login.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_login(
  db: pog.Connection,
  person_id: String,
  arg_2: String,
  arg_3: String,
  arg_4: BitArray,
  arg_5: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into browser.login (person_id, origin, username, sealed)
select $1::text, $2::text, $3::text, $4::bytea
where (select count(*) from browser.login
       where person_id = $1 and origin <> $2) < $5::bigint
on conflict (person_id, origin)
do update set username = excluded.username, sealed = excluded.sealed
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.bytea(arg_4))
  |> pog.parameter(pog.int(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
