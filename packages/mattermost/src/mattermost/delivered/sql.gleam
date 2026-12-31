//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/delivered/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `channels` query
/// defined in `./src/mattermost/delivered/sql/channels.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ChannelsRow {
  ChannelsRow(channel_id: String, user_id: String, last_post_ms: Int)
}

/// The channels of a chat with a message that can be read. One whose first message still
/// takes parts is read later, with what follows it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn channels(
  db: pog.Connection,
  surface: String,
) -> Result(pog.Returned(ChannelsRow), pog.QueryError) {
  let decoder = {
    use channel_id <- decode.field(0, decode.string)
    use user_id <- decode.field(1, decode.string)
    use last_post_ms <- decode.field(2, decode.int)
    decode.success(ChannelsRow(channel_id:, user_id:, last_post_ms:))
  }

  "-- The channels of a chat with a message that can be read. One whose first message still
-- takes parts is read later, with what follows it.
select
  channel_id,
  user_id,
  coalesce(max(received_ms), 0) as last_post_ms
from mattermost.delivered_post as post
where surface = $1 and not exists (
  select 1 from mattermost.delivered_post as open
  where open.surface = post.surface
    and open.channel_id = post.channel_id
    and open.received_ms <= post.received_ms
    and open.settles_ms > (extract(epoch from clock_timestamp()) * 1000)::bigint
)
group by channel_id, user_id;
"
  |> pog.query
  |> pog.parameter(pog.text(surface))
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
  post_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A message that was deleted while it waited.
delete from mattermost.delivered_post where post_id = $1 and surface = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.text(arg_2))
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
  post_id: String,
  message: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A message that was changed while it waited.
update mattermost.delivered_post set message = $2 where post_id = $1 and surface = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.text(message))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A message that the chat delivered. A repeated delivery, also of a message
/// that was handled, adds nothing. A further part of a message adds its files,
/// and its text if it has one. The time of a message is after everything that
/// was read of its channel, or a late delivery would never be read. A message
/// with `$6` above 0 is read that many milliseconds after its last part.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep(
  db: pog.Connection,
  post_id: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: Int,
  surface: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A message that the chat delivered. A repeated delivery, also of a message
-- that was handled, adds nothing. A further part of a message adds its files,
-- and its text if it has one. The time of a message is after everything that
-- was read of its channel, or a late delivery would never be read. A message
-- with `$6` above 0 is read that many milliseconds after its last part.
with given as (
  select
    (extract(epoch from clock_timestamp()) * 1000)::bigint as now_ms
)
insert into mattermost.delivered_post as kept
  (post_id, channel_id, user_id, message, files, received_ms, settles_ms,
    surface)
select $1, $2, $3, $4, $5,
  greatest(
    given.now_ms,
    coalesce(
      (select cursor_ms from mattermost.channel
        where surface = $7 and channel_id = $2), 0) + 1,
    coalesce(
      (select max(received_ms) from mattermost.delivered_post
        where surface = $7 and channel_id = $2),
      0) + 1),
  case when $6::int > 0 then given.now_ms + $6::int else 0 end,
  $7
from given
where not exists (
  select 1 from mattermost.post where post_id = $1 and surface = $7)
on conflict (surface, post_id) do update set
  message = coalesce(nullif(excluded.message, ''), kept.message),
  files = (kept.files::jsonb || excluded.files::jsonb)::text,
  -- A message that was read already is not hidden again.
  settles_ms = case
    when kept.settles_ms > (select now_ms from given) then excluded.settles_ms
    else 0
  end
where not kept.files::jsonb @> excluded.files::jsonb;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.int(arg_6))
  |> pog.parameter(pog.text(surface))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `waiting` query
/// defined in `./src/mattermost/delivered/sql/waiting.sql`.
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

/// The messages of a channel that wait, the oldest first, up to the first one
/// that still takes parts.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting(
  db: pog.Connection,
  channel_id: String,
  surface: String,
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

  "-- The messages of a channel that wait, the oldest first, up to the first one
-- that still takes parts.
select post_id, user_id, message, files, received_ms
from mattermost.delivered_post as post
where surface = $2
  and channel_id = $1
  and not exists (
    select 1 from mattermost.delivered_post as open
    where open.surface = post.surface
      and open.channel_id = post.channel_id
      and open.received_ms <= post.received_ms
      and open.settles_ms > (extract(epoch from clock_timestamp()) * 1000)::bigint
  )
order by received_ms;
"
  |> pog.query
  |> pog.parameter(pog.text(channel_id))
  |> pog.parameter(pog.text(surface))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
