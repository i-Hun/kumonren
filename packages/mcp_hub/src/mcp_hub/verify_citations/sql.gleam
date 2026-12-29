//// This module contains the code to run the sql queries defined in
//// `./src/mcp_hub/verify_citations/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `documents_read_by` query
/// defined in `./src/mcp_hub/verify_citations/sql/documents_read_by.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DocumentsReadByRow {
  DocumentsReadByRow(name: String, sha256: String, body: String)
}

/// The documents this turn has read, with their bodies.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn documents_read_by(
  db: pog.Connection,
  document_read_turn_id: String,
) -> Result(pog.Returned(DocumentsReadByRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use sha256 <- decode.field(1, decode.string)
    use body <- decode.field(2, decode.string)
    decode.success(DocumentsReadByRow(name:, sha256:, body:))
  }

  "-- The documents this turn has read, with their bodies.
select document.name, document.sha256, document.body
from mcp_hub.document_read
join mcp_hub.document on document.name = document_read.document_name
where document_read.turn_id = $1
order by document.name;
"
  |> pog.query
  |> pog.parameter(pog.text(document_read_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
