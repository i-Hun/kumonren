//// This module contains the code to run the sql queries defined in
//// `./src/registry/list_labelled/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `list_labelled` query
/// defined in `./src/registry/list_labelled/sql/list_labelled.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListLabelledRow {
  ListLabelledRow(
    scope: String,
    name: String,
    version: Int,
    state: String,
    sha256: String,
    author: String,
    changed_by: String,
    changed_at: Timestamp,
  )
}

/// The version under this label of every record that the caller may use: all
/// records of whole scopes, and single records of other scopes.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_labelled(
  db: pog.Connection,
  v_kind: String,
  arg_2: List(String),
  arg_3: List(String),
  arg_4: List(String),
  l_abel: String,
) -> Result(pog.Returned(ListLabelledRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use version <- decode.field(2, decode.int)
    use state <- decode.field(3, decode.string)
    use sha256 <- decode.field(4, decode.string)
    use author <- decode.field(5, decode.string)
    use changed_by <- decode.field(6, decode.string)
    use changed_at <- decode.field(7, pog.timestamp_decoder())
    decode.success(ListLabelledRow(
      scope:,
      name:,
      version:,
      state:,
      sha256:,
      author:,
      changed_by:,
      changed_at:,
    ))
  }

  "-- The version under this label of every record that the caller may use: all
-- records of whole scopes, and single records of other scopes.
select
  v.scope,
  v.name,
  v.version,
  v.state,
  v.sha256,
  v.author,
  v.changed_by,
  v.changed_at at time zone 'utc' as changed_at
from registry.resource_version v
where v.kind = $1
  and (
    v.scope = any($2)
    or (v.scope, v.name) in (
      select single.scope, single.name
      from unnest($3::text[], $4::text[]) as single (scope, name)
    )
  )
  and v.version = (
    select l.version
    from registry.resource_label l
    where l.scope = v.scope and l.kind = v.kind and l.name = v.name
      and l.label = $5
    order by l.move desc
    limit 1
  )
order by v.scope, v.name;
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
