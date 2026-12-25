//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/slack/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `channels` query
/// defined in `./src/mattermost/slack/sql/channels.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ChannelsRow {
  ChannelsRow(channel_id: String, user_id: String, last_post_ms: Int)
}

/// The channels with a message that waits.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn channels(
  db: pog.Connection,
) -> Result(pog.Returned(ChannelsRow), pog.QueryError) {
  let decoder = {
    use channel_id <- decode.field(0, decode.string)
    use user_id <- decode.field(1, decode.string)
    use last_post_ms <- decode.field(2, decode.int)
    decode.success(ChannelsRow(channel_id:, user_id:, last_post_ms:))
  }

  "-- The channels with a message that waits.
select channel_id, user_id, coalesce(max(received_ms), 0) as last_post_ms
from mattermost.slack_post
group by channel_id, user_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A message that was deleted while it waited.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A message that was deleted while it waited.
delete from mattermost.slack_post where post_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A message that was changed while it waited.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn edit(
  db: pog.Connection,
  arg_1: String,
  message: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A message that was changed while it waited.
update mattermost.slack_post set message = $2 where post_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(message))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A message that Slack delivered. A repeated delivery, also of a message that
/// was handled, adds nothing. Its time is after everything that was read of its
/// channel, or a late delivery would never be read.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A message that Slack delivered. A repeated delivery, also of a message that
-- was handled, adds nothing. Its time is after everything that was read of its
-- channel, or a late delivery would never be read.
insert into mattermost.slack_post
  (post_id, channel_id, user_id, message, files, received_ms)
select $1, $2, $3, $4, $5,
  greatest(
    (extract(epoch from clock_timestamp()) * 1000)::bigint,
    coalesce(
      (select cursor_ms from mattermost.channel where channel_id = $2), 0) + 1,
    coalesce(
      (select max(received_ms) from mattermost.slack_post where channel_id = $2),
      0) + 1)
where not exists (select 1 from mattermost.post where post_id = $1)
on conflict (post_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `waiting` query
/// defined in `./src/mattermost/slack/sql/waiting.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingRow {
  WaitingRow(
    post_id: String,
    user_id: String,
    message: String,
    files: String,
    received_ms: Int,
  )
}

/// The messages of a channel that wait, the oldest first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting(
  db: pog.Connection,
  channel_id: String,
) -> Result(pog.Returned(WaitingRow), pog.QueryError) {
  let decoder = {
    use post_id <- decode.field(0, decode.string)
    use user_id <- decode.field(1, decode.string)
    use message <- decode.field(2, decode.string)
    use files <- decode.field(3, decode.string)
    use received_ms <- decode.field(4, decode.int)
    decode.success(WaitingRow(
      post_id:,
      user_id:,
      message:,
      files:,
      received_ms:,
    ))
  }

  "-- The messages of a channel that wait, the oldest first.
select post_id, user_id, message, files, received_ms
from mattermost.slack_post
where channel_id = $1
order by received_ms;
"
  |> pog.query
  |> pog.parameter(pog.text(channel_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
