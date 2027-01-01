//// This module contains the code to run the sql queries defined in
//// `./test/mattermost/database/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The chat has taken nothing of this post for an hour more.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn age_failure(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The chat has taken nothing of this post for an hour more.
update mattermost.post set failing_since = failing_since - interval '1 hour'
where post_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `age_hold` query
/// defined in `./test/mattermost/database/sql/age_hold.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn age_hold(
  db: pog.Connection,
  arg_1: String,
  arg_2: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update mattermost.hold
set since = since - make_interval(secs => $2)
where channel_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.float(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `age_mention` query
/// defined in `./test/mattermost/database/sql/age_mention.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn age_mention(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update mattermost.pushed_mention
set written_ms = (extract(epoch from statement_timestamp()) * 1000)::bigint - 86400001
where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `forget_floor` query
/// defined in `./test/mattermost/database/sql/forget_floor.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_floor(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from mattermost.restored;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Nothing has been sent for this post for an hour.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pause(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Nothing has been sent for this post for an hour.
update mattermost.post
set failing_since = failing_since - interval '1 hour',
  failed_at = failed_at - interval '1 hour'
where post_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `stored_mention` query
/// defined in `./test/mattermost/database/sql/stored_mention.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type StoredMentionRow {
  StoredMentionRow(stored: Bool)
}

/// Runs the `stored_mention` query
/// defined in `./test/mattermost/database/sql/stored_mention.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn stored_mention(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(StoredMentionRow), pog.QueryError) {
  let decoder = {
    use stored <- decode.field(0, decode.bool)
    decode.success(StoredMentionRow(stored:))
  }

  "select exists(select 1 from mattermost.pushed_mention where request_id = $1) as stored;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
