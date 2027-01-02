//// This module contains the code to run the sql queries defined in
//// `./src/installation/schema/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `is_applied` query
/// defined in `./src/installation/schema/sql/is_applied.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type IsAppliedRow {
  IsAppliedRow(applied: Bool)
}

/// `scripts/migrate.sh` keeps the ledger and answers from it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn is_applied(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(IsAppliedRow), pog.QueryError) {
  let decoder = {
    use applied <- decode.field(0, decode.bool)
    decode.success(IsAppliedRow(applied:))
  }

  "-- `scripts/migrate.sh` keeps the ledger and answers from it.
select public.migration_applied($1) as applied;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `oldest_hub` query
/// defined in `./src/installation/schema/sql/oldest_hub.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OldestHubRow {
  OldestHubRow(oldest_hub: Int)
}

/// Runs the `oldest_hub` query
/// defined in `./src/installation/schema/sql/oldest_hub.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn oldest_hub(
  db: pog.Connection,
) -> Result(pog.Returned(OldestHubRow), pog.QueryError) {
  let decoder = {
    use oldest_hub <- decode.field(0, decode.int)
    decode.success(OldestHubRow(oldest_hub:))
  }

  "select oldest_hub from installation.state;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
