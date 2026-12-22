//// This module contains the code to run the sql queries defined in
//// `./src/mcp_hub/read_document/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_document` query
/// defined in `./src/mcp_hub/read_document/sql/find_document.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindDocumentRow {
  FindDocumentRow(name: String, sha256: String, body: String)
}

/// The document stored under this name, if any.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_document(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindDocumentRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use sha256 <- decode.field(1, decode.string)
    use body <- decode.field(2, decode.string)
    decode.success(FindDocumentRow(name:, sha256:, body:))
  }

  "-- The document stored under this name, if any.
select name, sha256, body
from mcp_hub.document
where name = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `record_read` query
/// defined in `./src/mcp_hub/read_document/sql/record_read.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RecordReadRow {
  RecordReadRow(document_name: String)
}

/// Marks that this turn has read this document. A repeat keeps one row and
/// returns none, so it is not recorded twice.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn record_read(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(RecordReadRow), pog.QueryError) {
  let decoder = {
    use document_name <- decode.field(0, decode.string)
    decode.success(RecordReadRow(document_name:))
  }

  "-- Marks that this turn has read this document. A repeat keeps one row and
-- returns none, so it is not recorded twice.
insert into mcp_hub.document_read (turn_id, document_name)
values ($1, $2)
on conflict (turn_id, document_name) do nothing
returning document_name;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
