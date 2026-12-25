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
) -> Result(pog.Returned(RevokeKeyRow), pog.QueryError) {
  let decoder = {
    use changed <- decode.field(0, decode.bool)
    decode.success(RevokeKeyRow(changed:))
  }

  "-- A repeat changes nothing.
update api_keys.program_key
set revoked_at = coalesce(revoked_at, now())
where id = $1
returning revoked_at = now() as changed;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `revoke_of_owner` query
/// defined in `./src/api_keys/revoke_key/sql/revoke_of_owner.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RevokeOfOwnerRow {
  RevokeOfOwnerRow(id: String)
}

/// Every key that an owner has, also one that ended by itself.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn revoke_of_owner(
  db: pog.Connection,
  owner: String,
) -> Result(pog.Returned(RevokeOfOwnerRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(RevokeOfOwnerRow(id:))
  }

  "-- Every key that an owner has, also one that ended by itself.
update api_keys.program_key
set revoked_at = now()
where owner = $1 and revoked_at is null
returning id;
"
  |> pog.query
  |> pog.parameter(pog.text(owner))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
