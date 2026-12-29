//// This module contains the code to run the sql queries defined in
//// `./src/mcp_hub/add_document/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_digest` query
/// defined in `./src/mcp_hub/add_document/sql/find_digest.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindDigestRow {
  FindDigestRow(sha256: String)
}

/// The digest stored under a name that was already taken.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_digest(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindDigestRow), pog.QueryError) {
  let decoder = {
    use sha256 <- decode.field(0, decode.string)
    decode.success(FindDigestRow(sha256:))
  }

  "-- The digest stored under a name that was already taken.
select sha256
from mcp_hub.document
where name = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `insert_document` query
/// defined in `./src/mcp_hub/add_document/sql/insert_document.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type InsertDocumentRow {
  InsertDocumentRow(sha256: String)
}

/// Stores an immutable document. A name that is taken stays as it was.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_document(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(InsertDocumentRow), pog.QueryError) {
  let decoder = {
    use sha256 <- decode.field(0, decode.string)
    decode.success(InsertDocumentRow(sha256:))
  }

  "-- Stores an immutable document. A name that is taken stays as it was.
insert into mcp_hub.document (name, sha256, body)
values ($1, $2, $3)
on conflict (name) do nothing
returning sha256;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
