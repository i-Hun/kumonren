//// This module contains the code to run the sql queries defined in
//// `./src/registry/read_version/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `read_labelled` query
/// defined in `./src/registry/read_version/sql/read_labelled.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadLabelledRow {
  ReadLabelledRow(
    version: Int,
    state: String,
    sha256: String,
    author: String,
    changed_by: String,
    changed_at: Timestamp,
    body: String,
  )
}

/// The version under a label. One statement, so a move at the same moment
/// gives the old version or the new one and never a mix.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_labelled(
  db: pog.Connection,
  v_scope: String,
  v_kind: String,
  v_name: String,
  arg_4: List(String),
  l_abel: String,
) -> Result(pog.Returned(ReadLabelledRow), pog.QueryError) {
  let decoder = {
    use version <- decode.field(0, decode.int)
    use state <- decode.field(1, decode.string)
    use sha256 <- decode.field(2, decode.string)
    use author <- decode.field(3, decode.string)
    use changed_by <- decode.field(4, decode.string)
    use changed_at <- decode.field(5, pog.timestamp_decoder())
    use body <- decode.field(6, decode.string)
    decode.success(ReadLabelledRow(
      version:,
      state:,
      sha256:,
      author:,
      changed_by:,
      changed_at:,
      body:,
    ))
  }

  "-- The version under a label. One statement, so a move at the same moment
-- gives the old version or the new one and never a mix.
select
  v.version,
  v.state,
  v.sha256,
  v.author,
  v.changed_by,
  v.changed_at at time zone 'utc' as changed_at,
  v.body
from registry.resource_version v
where v.scope = $1 and v.kind = $2 and v.name = $3 and v.scope = any($4)
  and v.version = (
    select l.version
    from registry.resource_label l
    where l.scope = $1 and l.kind = $2 and l.name = $3 and l.label = $5
    order by l.move desc
    limit 1
  );
"
  |> pog.query
  |> pog.parameter(pog.text(v_scope))
  |> pog.parameter(pog.text(v_kind))
  |> pog.parameter(pog.text(v_name))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.parameter(pog.text(l_abel))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_numbered` query
/// defined in `./src/registry/read_version/sql/read_numbered.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadNumberedRow {
  ReadNumberedRow(
    version: Int,
    state: String,
    sha256: String,
    author: String,
    changed_by: String,
    changed_at: Timestamp,
    body: String,
  )
}

/// One version in any state with its text.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_numbered(
  db: pog.Connection,
  scope: String,
  kind: String,
  name: String,
  arg_4: List(String),
  arg_5: Int,
) -> Result(pog.Returned(ReadNumberedRow), pog.QueryError) {
  let decoder = {
    use version <- decode.field(0, decode.int)
    use state <- decode.field(1, decode.string)
    use sha256 <- decode.field(2, decode.string)
    use author <- decode.field(3, decode.string)
    use changed_by <- decode.field(4, decode.string)
    use changed_at <- decode.field(5, pog.timestamp_decoder())
    use body <- decode.field(6, decode.string)
    decode.success(ReadNumberedRow(
      version:,
      state:,
      sha256:,
      author:,
      changed_by:,
      changed_at:,
      body:,
    ))
  }

  "-- One version in any state with its text.
select
  version,
  state,
  sha256,
  author,
  changed_by,
  changed_at at time zone 'utc' as changed_at,
  body
from registry.resource_version
where scope = $1 and kind = $2 and name = $3 and scope = any($4)
  and version = $5;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(kind))
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.parameter(pog.int(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
