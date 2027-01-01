//// This module contains the code to run the sql queries defined in
//// `./src/registry/read_labelled_many/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `read_labelled_many` query
/// defined in `./src/registry/read_labelled_many/sql/read_labelled_many.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadLabelledManyRow {
  ReadLabelledManyRow(
    scope: String,
    name: String,
    version: Int,
    state: String,
    sha256: String,
    author: String,
    changed_by: String,
    changed_at: Timestamp,
    body: String,
  )
}

/// `read_labelled` for many records of one kind in one statement: the version
/// under a label of each wanted record that the caller may use, with its text.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_labelled_many(
  db: pog.Connection,
  v_kind: String,
  arg_2: List(String),
  arg_3: List(String),
  arg_4: List(String),
  l_abel: String,
) -> Result(pog.Returned(ReadLabelledManyRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use version <- decode.field(2, decode.int)
    use state <- decode.field(3, decode.string)
    use sha256 <- decode.field(4, decode.string)
    use author <- decode.field(5, decode.string)
    use changed_by <- decode.field(6, decode.string)
    use changed_at <- decode.field(7, pog.timestamp_decoder())
    use body <- decode.field(8, decode.string)
    decode.success(ReadLabelledManyRow(
      scope:,
      name:,
      version:,
      state:,
      sha256:,
      author:,
      changed_by:,
      changed_at:,
      body:,
    ))
  }

  "-- `read_labelled` for many records of one kind in one statement: the version
-- under a label of each wanted record that the caller may use, with its text.
select
  v.scope,
  v.name,
  v.version,
  v.state,
  v.sha256,
  v.author,
  v.changed_by,
  v.changed_at at time zone 'utc' as changed_at,
  v.body
from registry.resource_version v
where v.kind = $1
  and v.scope = any($2)
  and (v.scope, v.name) in (
    select wanted.scope, wanted.name
    from unnest($3::text[], $4::text[]) as wanted (scope, name)
  )
  and v.version = (
    select l.version
    from registry.resource_label l
    where l.scope = v.scope and l.kind = v.kind and l.name = v.name
      and l.label = $5
    order by l.move desc
    limit 1
  );
"
  |> pog.query
  |> pog.parameter(pog.text(v_kind))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_3))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.parameter(pog.text(l_abel))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
