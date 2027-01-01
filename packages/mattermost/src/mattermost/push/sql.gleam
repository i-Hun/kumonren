//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/push/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `context` query
/// defined in `./src/mattermost/push/sql/context.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ContextRow {
  ContextRow(
    id: String,
    parent: String,
    sender_id: String,
    author: String,
    body: String,
    written_ms: Int,
  )
}

/// Runs the `context` query
/// defined in `./src/mattermost/push/sql/context.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn context(
  db: pog.Connection,
  p_request_id: String,
) -> Result(pog.Returned(ContextRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use parent <- decode.field(1, decode.string)
    use sender_id <- decode.field(2, decode.string)
    use author <- decode.field(3, decode.string)
    use body <- decode.field(4, decode.string)
    use written_ms <- decode.field(5, decode.int)
    decode.success(ContextRow(
      id:,
      parent:,
      sender_id:,
      author:,
      body:,
      written_ms:,
    ))
  }

  "with recursive scope as (
  select p.room_id, p.topic_id, p.root_id, p.reply_id, p.parent_id,
    greatest(
      r.allowed_since_ms, s.enabled_since_ms,
      (extract(epoch from statement_timestamp()) * 1000)::bigint - 604800000
    ) as oldest_ms
  from mattermost.pushed_mention p
  join mattermost.room r on r.room_id = p.room_id
  cross join mattermost.sharing s
  where p.request_id = $1 and p.telegram and r.present
    and s.enabled_since_ms <= p.written_ms and r.allowed_since_ms <= p.written_ms
), ancestors(post_id, parent_id, sender_id, author, body, written_ms, depth) as (
  select h.post_id, h.parent_id, h.sender_id, h.author, h.body, h.written_ms, 1
  from scope s
  join mattermost.telegram_recent h on h.room_id = s.room_id
    and h.topic_id = s.topic_id and h.post_id = nullif(s.parent_id, '')::bigint
    and h.written_ms >= s.oldest_ms
  where s.topic_id = '' and h.post_id < s.reply_id::bigint
  union all
  select h.post_id, h.parent_id, h.sender_id, h.author, h.body, h.written_ms, a.depth + 1
  from ancestors a
  cross join scope s
  join mattermost.telegram_recent h on h.room_id = s.room_id
    and h.topic_id = s.topic_id and h.post_id = a.parent_id
    and h.written_ms >= s.oldest_ms
  where a.depth < 100 and h.post_id < a.post_id
), history as (
  select post_id, parent_id, sender_id, author, body, written_ms from ancestors
  union all
  select h.post_id, h.parent_id, h.sender_id, h.author, h.body, h.written_ms
  from scope s
  join mattermost.telegram_recent h on h.room_id = s.room_id
    and h.topic_id = s.topic_id and h.root_id = s.root_id
    and h.written_ms >= s.oldest_ms
  where s.topic_id <> '' and h.post_id < s.reply_id::bigint
)
select post_id::text as id, coalesce(nullif(parent_id, 0)::text, '') as parent,
  sender_id, author, body, written_ms
from history
order by written_ms, post_id;
"
  |> pog.query
  |> pog.parameter(pog.text(p_request_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `done` query
/// defined in `./src/mattermost/push/sql/done.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn done(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from mattermost.pushed_mention where request_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Do not let another delivery of the original revive the deleted request.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_slack(
  db: pog.Connection,
  request_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Do not let another delivery of the original revive the deleted request.
with removed as (
  delete from mattermost.pushed_mention
  where request_id = $1 and not telegram
  returning request_id, room_id, sender_id
)
insert into mattermost.post (post_id, channel_id, mattermost_user_id, surface, done_at)
select request_id, room_id, sender_id, 'slack', clock_timestamp() from removed
on conflict (surface, post_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// An edit can change a request that is still waiting but starts no new one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn edit_slack(
  db: pog.Connection,
  request_id: String,
  body: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- An edit can change a request that is still waiting but starts no new one.
update mattermost.pushed_mention
set body = $2
where request_id = $1 and not telegram;
"
  |> pog.query
  |> pog.parameter(pog.text(request_id))
  |> pog.parameter(pog.text(body))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// An edit updates only posts we have already kept; an edit is not a mention.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn edit_telegram(
  db: pog.Connection,
  room_id: String,
  arg_2: String,
  sender_id: String,
  body: String,
  body_1: String,
  arg_6: Bool,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- An edit updates only posts we have already kept; an edit is not a mention.
with recent as (
  update mattermost.telegram_recent
  set body = $4
  where room_id = $1 and post_id = $2::text::bigint and sender_id = $3
), removed as (
  delete from mattermost.pushed_mention
  where telegram and request_id = $1 || '-' || $2 and sender_id = $3
    and not $6::boolean
  returning request_id, room_id, sender_id
), revised as (
  update mattermost.pushed_mention
  set body = $5
  where telegram and request_id = $1 || '-' || $2 and sender_id = $3
    and $6
)
insert into mattermost.post (post_id, channel_id, mattermost_user_id, surface, done_at)
select request_id, room_id, sender_id, 'telegram', clock_timestamp() from removed
on conflict (surface, post_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(room_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(sender_id))
  |> pog.parameter(pog.text(body))
  |> pog.parameter(pog.text(body_1))
  |> pog.parameter(pog.bool(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `is_open` query
/// defined in `./src/mattermost/push/sql/is_open.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type IsOpenRow {
  IsOpenRow(files: Bool)
}

/// Whether a channel is read now, and whether its files are.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn is_open(
  db: pog.Connection,
  r_oom_id: String,
) -> Result(pog.Returned(IsOpenRow), pog.QueryError) {
  let decoder = {
    use files <- decode.field(0, decode.bool)
    decode.success(IsOpenRow(files:))
  }

  "-- Whether a channel is read now, and whether its files are.
select r.files
from mattermost.room r
cross join mattermost.sharing s
where r.room_id = $1 and r.present
  and r.allowed_since_ms is not null and s.enabled_since_ms is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(r_oom_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Only a mention that has not been handled can enter the inbox.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_mention(
  db: pog.Connection,
  post_id: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: String,
  arg_8: String,
  arg_9: Int,
  arg_10: Bool,
  arg_11: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Only a mention that has not been handled can enter the inbox.
insert into mattermost.pushed_mention (
  request_id, room_id, root_id, topic_id, reply_id, parent_id, sender_id,
  body, written_ms, telegram, files
)
select $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11
where not exists (
    select 1 from mattermost.post
    where post_id = $1
      and surface = case when $10 then 'telegram' else 'slack' end
  )
  and $9 >= (extract(epoch from statement_timestamp()) * 1000)::bigint - 86400000
on conflict (request_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.text(arg_8))
  |> pog.parameter(pog.int(arg_9))
  |> pog.parameter(pog.bool(arg_10))
  |> pog.parameter(pog.text(arg_11))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `keep_recent` query
/// defined in `./src/mattermost/push/sql/keep_recent.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type KeepRecentRow {
  KeepRecentRow(root_id: String, kept: Bool)
}

/// A reply inherits the known parent's root. For a parent we have never
/// seen, fall back to that parent's id, not to the reply's own id.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_recent(
  db: pog.Connection,
  room_id: String,
  topic_id: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: String,
  arg_8: Int,
  arg_9: Int,
) -> Result(pog.Returned(KeepRecentRow), pog.QueryError) {
  let decoder = {
    use root_id <- decode.field(0, decode.string)
    use kept <- decode.field(1, decode.bool)
    decode.success(KeepRecentRow(root_id:, kept:))
  }

  "-- A reply inherits the known parent's root. For a parent we have never
-- seen, fall back to that parent's id, not to the reply's own id.
with thread as (
  select coalesce(
    nullif($2::text, ''),
    (select root_id from mattermost.telegram_recent
     where room_id = $1 and post_id = nullif($4::text, '')::bigint
       and topic_id = $2 and written_ms >= $9::bigint
       and written_ms >= (extract(epoch from statement_timestamp()) * 1000)::bigint - 604800000),
    nullif($4, ''),
    $3::text
  ) as root_id
), kept as (
  insert into mattermost.telegram_recent (
    room_id, topic_id, root_id, post_id, parent_id, sender_id, author, body, written_ms
  )
  select $1, $2, thread.root_id, $3::text::bigint,
    coalesce(nullif($4::text, '')::bigint, 0), $5, $6, $7, $8::bigint
  from thread
  where $8 >= (extract(epoch from statement_timestamp()) * 1000)::bigint - 604800000
  on conflict (room_id, post_id) do nothing
  returning root_id
)
select coalesce(
    (select root_id from kept),
    (select root_id from mattermost.telegram_recent
     where room_id = $1 and post_id = $3::text::bigint and topic_id = $2),
    thread.root_id
  ) as root_id,
  exists(select 1 from kept) as kept
from thread;
"
  |> pog.query
  |> pog.parameter(pog.text(room_id))
  |> pog.parameter(pog.text(topic_id))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.int(arg_8))
  |> pog.parameter(pog.int(arg_9))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `keep_reply` query
/// defined in `./src/mattermost/push/sql/keep_reply.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type KeepReplyRow {
  KeepReplyRow(kept: Bool)
}

/// A sent reply carries the root accepted at intake, even if the original
/// mention has already fallen out of recent history.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_reply(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: String,
  arg_8: String,
  arg_9: Int,
  arg_10: Int,
) -> Result(pog.Returned(KeepReplyRow), pog.QueryError) {
  let decoder = {
    use kept <- decode.field(0, decode.bool)
    decode.success(KeepReplyRow(kept:))
  }

  "-- A sent reply carries the root accepted at intake, even if the original
-- mention has already fallen out of recent history.
with kept as (
  insert into mattermost.telegram_recent (
    room_id, topic_id, root_id, post_id, parent_id, sender_id, author, body, written_ms
  )
  select $1::text, $2::text, $3::text, $4::text::bigint, $5::text::bigint,
    $6::text, $7::text, $8::text, $9::bigint
  where $9 >= greatest(
    $10::bigint,
    (extract(epoch from statement_timestamp()) * 1000)::bigint - 604800000
  )
  on conflict (room_id, post_id) do nothing
  returning post_id
)
select exists(select 1 from kept) as kept;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.text(arg_8))
  |> pog.parameter(pog.int(arg_9))
  |> pog.parameter(pog.int(arg_10))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_open` query
/// defined in `./src/mattermost/push/sql/lock_open.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockOpenRow {
  LockOpenRow(since_ms: Int)
}

/// Sharing is locked before the room, like room configuration writes. The room
/// lock also serializes the inserts and trimming of one chat's history.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_open(
  db: pog.Connection,
  r_oom_id: String,
  arg_2: Int,
) -> Result(pog.Returned(LockOpenRow), pog.QueryError) {
  let decoder = {
    use since_ms <- decode.field(0, decode.int)
    decode.success(LockOpenRow(since_ms:))
  }

  "-- Sharing is locked before the room, like room configuration writes. The room
-- lock also serializes the inserts and trimming of one chat's history.
with setting as materialized (
  select enabled_since_ms from mattermost.sharing
  where only_row and enabled_since_ms <= $2::bigint
  for share
)
select greatest(setting.enabled_since_ms, open.allowed_since_ms) as since_ms
from setting
cross join lateral (
  select r.allowed_since_ms from mattermost.room r
  where r.room_id = $1 and r.present and r.allowed_since_ms <= $2::bigint
    and setting.enabled_since_ms <= $2::bigint
  for no key update
) open;
"
  |> pog.query
  |> pog.parameter(pog.text(r_oom_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `pending` query
/// defined in `./src/mattermost/push/sql/pending.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PendingRow {
  PendingRow(
    request_id: String,
    room_id: String,
    root_id: String,
    topic_id: String,
    reply_id: String,
    sender_id: String,
    body: String,
    written_ms: Int,
    telegram: Bool,
    files: String,
  )
}

/// Runs the `pending` query
/// defined in `./src/mattermost/push/sql/pending.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pending(
  db: pog.Connection,
) -> Result(pog.Returned(PendingRow), pog.QueryError) {
  let decoder = {
    use request_id <- decode.field(0, decode.string)
    use room_id <- decode.field(1, decode.string)
    use root_id <- decode.field(2, decode.string)
    use topic_id <- decode.field(3, decode.string)
    use reply_id <- decode.field(4, decode.string)
    use sender_id <- decode.field(5, decode.string)
    use body <- decode.field(6, decode.string)
    use written_ms <- decode.field(7, decode.int)
    use telegram <- decode.field(8, decode.bool)
    use files <- decode.field(9, decode.string)
    decode.success(PendingRow(
      request_id:,
      room_id:,
      root_id:,
      topic_id:,
      reply_id:,
      sender_id:,
      body:,
      written_ms:,
      telegram:,
      files:,
    ))
  }

  "select p.request_id, p.room_id, p.root_id, p.topic_id, p.reply_id,
  p.sender_id, p.body, p.written_ms, p.telegram, p.files
from mattermost.pushed_mention p
join mattermost.room r on r.room_id = p.room_id
cross join mattermost.sharing s
where r.present and s.enabled_since_ms <= p.written_ms
  and r.allowed_since_ms <= p.written_ms
  and p.written_ms >= (extract(epoch from statement_timestamp()) * 1000)::bigint - 86400000
order by p.written_ms, p.request_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `prune` query
/// defined in `./src/mattermost/push/sql/prune.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn prune(db: pog.Connection) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "with expired as (
  delete from mattermost.pushed_mention
  where written_ms < (extract(epoch from statement_timestamp()) * 1000)::bigint - 86400000
)
delete from mattermost.telegram_recent
where written_ms < (extract(epoch from statement_timestamp()) * 1000)::bigint - 604800000;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Notice a group without changing its settings.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn see_group(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Bool,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Notice a group without changing its settings.
insert into mattermost.room (room_id, name, private, surface)
values ($1, $2, $3, 'telegram')
on conflict (room_id) do update
set name = excluded.name, private = excluded.private, present = true
where room.surface = excluded.surface;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.bool(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `trim_thread` query
/// defined in `./src/mattermost/push/sql/trim_thread.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn trim_thread(
  db: pog.Connection,
  room_id: String,
  topic_id: String,
  root_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from mattermost.telegram_recent
where room_id = $1 and post_id in (
  select post_id from mattermost.telegram_recent
  where room_id = $1 and topic_id = $2 and root_id = $3
  order by written_ms desc, post_id desc offset 100
);
"
  |> pog.query
  |> pog.parameter(pog.text(room_id))
  |> pog.parameter(pog.text(topic_id))
  |> pog.parameter(pog.text(root_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
