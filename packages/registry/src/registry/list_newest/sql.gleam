//// This module contains the code to run the sql queries defined in
//// `./src/registry/list_newest/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `list_newest` query
/// defined in `./src/registry/list_newest/sql/list_newest.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListNewestRow {
  ListNewestRow(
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

/// The newest version of every record of these scopes, whatever its state.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_newest(
  db: pog.Connection,
  v_kind: String,
  arg_2: List(String),
) -> Result(pog.Returned(ListNewestRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use version <- decode.field(2, decode.int)
    use state <- decode.field(3, decode.string)
    use sha256 <- decode.field(4, decode.string)
    use author <- decode.field(5, decode.string)
    use changed_by <- decode.field(6, decode.string)
    use changed_at <- decode.field(7, pog.timestamp_decoder())
    decode.success(ListNewestRow(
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

  "-- The newest version of every record of these scopes, whatever its state.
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
  and v.scope = any($2)
  and not exists (
    select 1
    from registry.resource_version later
    where later.scope = v.scope and later.kind = v.kind
      and later.name = v.name and later.version > v.version
  )
order by v.scope, v.name;
"
  |> pog.query
  |> pog.parameter(pog.text(v_kind))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
