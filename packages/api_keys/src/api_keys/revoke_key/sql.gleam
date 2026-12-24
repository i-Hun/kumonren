//// This module contains the code to run the sql queries defined in
//// `./src/api_keys/revoke_key/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// After a restore: the backup does not know which keys were revoked since.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn revoke_every_key(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- After a restore: the backup does not know which keys were revoked since.
update api_keys.program_key
set revoked_at = now()
where revoked_at is null;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `revoke_key` query
/// defined in `./src/api_keys/revoke_key/sql/revoke_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RevokeKeyRow {
  RevokeKeyRow(changed: Bool)
}

/// A repeat changes nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn revoke_key(
  db: pog.Connection,
  id: String,
  person_id: String,
) -> Result(pog.Returned(RevokeKeyRow), pog.QueryError) {
  let decoder = {
    use changed <- decode.field(0, decode.bool)
    decode.success(RevokeKeyRow(changed:))
  }

  "-- A repeat changes nothing.
update api_keys.program_key
set revoked_at = coalesce(revoked_at, now())
where id = $1 and person_id = $2
returning revoked_at = now() as changed;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.text(person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
