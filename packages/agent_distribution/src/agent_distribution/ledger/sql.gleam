//// This module contains the code to run the sql queries defined in
//// `./src/agent_distribution/ledger/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Runs the `erase` query
/// defined in `./src/agent_distribution/ledger/sql/erase.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from agent_distribution.installation where owner = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find` query
/// defined in `./src/agent_distribution/ledger/sql/find.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindRow {
  FindRow(
    name: String,
    source: String,
    commit_id: String,
    reviewed: String,
    approval: String,
    revision: Int,
    entries: String,
  )
}

/// Runs the `find` query
/// defined in `./src/agent_distribution/ledger/sql/find.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use source <- decode.field(1, decode.string)
    use commit_id <- decode.field(2, decode.string)
    use reviewed <- decode.field(3, decode.string)
    use approval <- decode.field(4, decode.string)
    use revision <- decode.field(5, decode.int)
    use entries <- decode.field(6, decode.string)
    decode.success(FindRow(
      name:,
      source:,
      commit_id:,
      reviewed:,
      approval:,
      revision:,
      entries:,
    ))
  }

  "select name, source, commit_id, reviewed, approval, revision, entries
from agent_distribution.installation where owner = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `hold` query
/// defined in `./src/agent_distribution/ledger/sql/hold.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldRow {
  HoldRow(locked: Bool)
}

/// Even a first install and an erasure must wait for one another.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(HoldRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.bool)
    decode.success(HoldRow(locked:))
  }

  "-- Even a first install and an erasure must wait for one another.
select true as locked from pg_advisory_xact_lock(
  hashtextextended('agent_distribution.owner:' || $1::text, 0)
);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `save` query
/// defined in `./src/agent_distribution/ledger/sql/save.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SaveRow {
  SaveRow(revision: Int)
}

/// Runs the `save` query
/// defined in `./src/agent_distribution/ledger/sql/save.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: Int,
  arg_8: String,
) -> Result(pog.Returned(SaveRow), pog.QueryError) {
  let decoder = {
    use revision <- decode.field(0, decode.int)
    decode.success(SaveRow(revision:))
  }

  "insert into agent_distribution.installation as current (
  owner, name, source, commit_id, reviewed, approval, revision, entries
) values ($1, $2, $3, $4, $5, $6, $7, $8)
on conflict (owner) do update set
  commit_id = excluded.commit_id,
  reviewed = excluded.reviewed,
  approval = excluded.approval,
  revision = excluded.revision,
  entries = excluded.entries
where current.name = excluded.name and current.source = excluded.source
  and current.revision + 1 = excluded.revision
returning revision;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.int(arg_7))
  |> pog.parameter(pog.text(arg_8))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
