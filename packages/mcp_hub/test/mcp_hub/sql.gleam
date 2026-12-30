//// This module contains the code to run the sql queries defined in
//// `./test/mcp_hub/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `blocked_by` query
/// defined in `./test/mcp_hub/sql/blocked_by.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type BlockedByRow {
  BlockedByRow(blocked: Bool)
}

/// Runs the `blocked_by` query
/// defined in `./test/mcp_hub/sql/blocked_by.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn blocked_by(
  db: pog.Connection,
  arg_1: Int,
  arg_2: Int,
) -> Result(pog.Returned(BlockedByRow), pog.QueryError) {
  let decoder = {
    use blocked <- decode.field(0, decode.bool)
    decode.success(BlockedByRow(blocked:))
  }

  "select $1::int = any(pg_blocking_pids($2::int)) as blocked;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Changes a document. The trigger must refuse this.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn change_document(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Changes a document. The trigger must refuse this.
update mcp_hub.document
set body = 'changed'
where name = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Changes a row of reads. The trigger must refuse this.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn change_document_read(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Changes a row of reads. The trigger must refuse this.
update mcp_hub.document_read
set document_name = document_name
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `current_backend` query
/// defined in `./test/mcp_hub/sql/current_backend.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CurrentBackendRow {
  CurrentBackendRow(pid: Int)
}

/// Runs the `current_backend` query
/// defined in `./test/mcp_hub/sql/current_backend.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn current_backend(
  db: pog.Connection,
) -> Result(pog.Returned(CurrentBackendRow), pog.QueryError) {
  let decoder = {
    use pid <- decode.field(0, decode.int)
    decode.success(CurrentBackendRow(pid:))
  }

  "select pg_backend_pid() as pid;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Deletes a document. The trigger must refuse this.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_document(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Deletes a document. The trigger must refuse this.
delete from mcp_hub.document
where name = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Deletes the reads of a turn. The trigger must refuse this.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_document_read(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Deletes the reads of a turn. The trigger must refuse this.
delete from mcp_hub.document_read
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Let the test pause a save before the key row is visible.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_key_writes(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Let the test pause a save before the key row is visible.
lock table mcp_hub.server_key in share mode;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A digest that does not belong to the body. The check must refuse this.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn insert_wrong_digest(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A digest that does not belong to the body. The check must refuse this.
insert into mcp_hub.document (name, sha256, body)
values ($1, '0000000000000000000000000000000000000000000000000000000000000000', $2);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Empties the reads. The trigger must refuse this.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn truncate_document_reads(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Empties the reads. The trigger must refuse this.
truncate mcp_hub.document_read;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Empties the documents. The trigger must refuse this.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn truncate_documents(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Empties the documents. The trigger must refuse this.
truncate mcp_hub.document;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
