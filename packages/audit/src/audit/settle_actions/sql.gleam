//// This module contains the code to run the sql queries defined in
//// `./src/audit/settle_actions/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `limit_wait` query
/// defined in `./src/audit/settle_actions/sql/limit_wait.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LimitWaitRow {
  LimitWaitRow(lock_timeout: String)
}

/// For this transaction only.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn limit_wait(
  db: pog.Connection,
) -> Result(pog.Returned(LimitWaitRow), pog.QueryError) {
  let decoder = {
    use lock_timeout <- decode.field(0, decode.string)
    decode.success(LimitWaitRow(lock_timeout:))
  }

  "-- For this transaction only.
select set_config('lock_timeout', '2s', true) as lock_timeout;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_log` query
/// defined in `./src/audit/settle_actions/sql/lock_log.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockLogRow {
  LockLogRow(locked: Int)
}

/// Waits for every transaction that has written an entry and not ended. New ones
/// wait behind this one, so it gives up soon.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_log(
  db: pog.Connection,
) -> Result(pog.Returned(LockLogRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.int)
    decode.success(LockLogRow(locked:))
  }

  "-- Waits for every transaction that has written an entry and not ended. New ones
-- wait behind this one, so it gives up soon.
select 1 as locked
from pg_advisory_xact_lock(hashtextextended('audit.action', 0));
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `newest_action` query
/// defined in `./src/audit/settle_actions/sql/newest_action.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type NewestActionRow {
  NewestActionRow(id: Int)
}

/// Runs the `newest_action` query
/// defined in `./src/audit/settle_actions/sql/newest_action.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn newest_action(
  db: pog.Connection,
) -> Result(pog.Returned(NewestActionRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.int)
    decode.success(NewestActionRow(id:))
  }

  "select coalesce(max(id), 0) as id
from audit.action;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
