//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/restored/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A channel that was closed after the backup must not be read again.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn close_every_room(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A channel that was closed after the backup must not be read again.
update mattermost.room
set allowed_since_ms = null, team_id = null, files = false, approval = false
where allowed_since_ms is not null;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Nothing is delivered for a post from before the restore.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn close_posts(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Nothing is delivered for a post from before the restore.
update mattermost.post set done_at = clock_timestamp() where done_at is null;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A link that was removed after the backup must not come back.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_every_account(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A link that was removed after the backup must not come back.
delete from mattermost.account;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Its sender may have answered the question since.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_every_card(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Its sender may have answered the question since.
delete from mattermost.pending_card;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `drop_every_code` query
/// defined in `./src/mattermost/restored/sql/drop_every_code.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_every_code(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from mattermost.link_code;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The chat delivered them to the database of the backup: some were handled
/// since.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_every_delivered_post(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The chat delivered them to the database of the backup: some were handled
-- since.
delete from mattermost.delivered_post;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A thread that was removed after the backup must not get output again.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_every_destination(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A thread that was removed after the backup must not get output again.
delete from mattermost.destination;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The posts that waited are older than the floor.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_every_hold(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The posts that waited are older than the floor.
delete from mattermost.hold;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A mention that waited in the backup may have been answered since.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_every_mention(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A mention that waited in the backup may have been answered since.
delete from mattermost.pushed_mention;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Posts of groups that the bot may have left since.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_every_recent_post(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Posts of groups that the bot may have left since.
delete from mattermost.telegram_recent;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Numbers and times of the database of the backup.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_every_whatsapp_chat(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Numbers and times of the database of the backup.
delete from mattermost.whatsapp_chat;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_floor` query
/// defined in `./src/mattermost/restored/sql/read_floor.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadFloorRow {
  ReadFloorRow(floor_ms: Int)
}

/// The floor of the last restore.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_floor(
  db: pog.Connection,
) -> Result(pog.Returned(ReadFloorRow), pog.QueryError) {
  let decoder = {
    use floor_ms <- decode.field(0, decode.int)
    decode.success(ReadFloorRow(floor_ms:))
  }

  "-- The floor of the last restore.
select floor_ms from mattermost.restored;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Now plus the overlap of the poller, by the clock of the database. Every
/// restore moves it: what a backup holds of an earlier one says nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_floor(
  db: pog.Connection,
  arg_1: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Now plus the overlap of the poller, by the clock of the database. Every
-- restore moves it: what a backup holds of an earlier one says nothing.
insert into mattermost.restored (floor_ms)
values ((extract(epoch from clock_timestamp()) * 1000)::bigint + $1)
on conflict (only_row) do update set floor_ms = excluded.floor_ms;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
