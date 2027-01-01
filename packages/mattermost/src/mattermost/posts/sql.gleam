//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/posts/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A post with nothing left to do. What the chat delivered of it is not needed now.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_handled(
  db: pog.Connection,
  post_id: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A post with nothing left to do. What the chat delivered of it is not needed now.
with forgotten as (delete from mattermost.delivered_post
  where post_id = $1 and surface = $4)
insert into mattermost.post (post_id, channel_id, mattermost_user_id, surface, done_at)
values ($1, $2, $3, $4, clock_timestamp())
on conflict (surface, post_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A post that became a message and waits for its result.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_message(
  db: pog.Connection,
  post_id: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: Int,
  arg_7: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A post that became a message and waits for its result.
with forgotten as (delete from mattermost.delivered_post
  where post_id = $1 and surface = $7)
insert into mattermost.post
  (post_id, channel_id, mattermost_user_id, person_id, session_id, sequence, surface)
values ($1, $2, $3, $4, $5, $6, $7)
on conflict (surface, post_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.int(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `ask_again` query
/// defined in `./src/mattermost/posts/sql/ask_again.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AskAgainRow {
  AskAgainRow(channel_id: String, since_ms: Int)
}

/// The channels of a chat that were read, and from when on each is asked for what was
/// written while nothing was delivered: from a minute before the last message
/// that was read, and never more than a day back.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn ask_again(
  db: pog.Connection,
  c_surface: String,
) -> Result(pog.Returned(AskAgainRow), pog.QueryError) {
  let decoder = {
    use channel_id <- decode.field(0, decode.string)
    use since_ms <- decode.field(1, decode.int)
    decode.success(AskAgainRow(channel_id:, since_ms:))
  }

  "-- The channels of a chat that were read, and from when on each is asked for what was
-- written while nothing was delivered: from a minute before the last message
-- that was read, and never more than a day back.
select
  channel_id,
  coalesce(
    greatest(
      cursor_ms - 60000,
      (extract(epoch from clock_timestamp()) * 1000)::bigint - 86400000),
    0) as since_ms
from mattermost.channel c
where c.surface = $1
  and not exists (select from mattermost.room r where r.room_id = c.channel_id)
order by cursor_ms desc;
"
  |> pog.query
  |> pog.parameter(pog.text(c_surface))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `brought` query
/// defined in `./src/mattermost/posts/sql/brought.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type BroughtRow {
  BroughtRow(brought: Bool)
}

/// Whether a post brings the answer of a turn: that of the message that opened it,
/// or one of a message that it took in earlier. A run that joined brings nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn brought(
  db: pog.Connection,
  session_id: String,
  arg_2: Int,
  arg_3: List(Int),
) -> Result(pog.Returned(BroughtRow), pog.QueryError) {
  let decoder = {
    use brought <- decode.field(0, decode.bool)
    decode.success(BroughtRow(brought:))
  }

  "-- Whether a post brings the answer of a turn: that of the message that opened it,
-- or one of a message that it took in earlier. A run that joined brings nothing.
select exists (
  select 1 from mattermost.post
  where session_id = $1
    and (sequence = $2
      or (sequence = any($3::bigint[]) and post_id not like 'run-%'))
) as brought;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The chat did not take the card.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn card_refused(
  db: pog.Connection,
  post_id: String,
  surface: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The chat did not take the card.
update mattermost.post set sending_card = null, sending_digest = null
where post_id = $1 and surface = $2 and sending_card = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.text(surface))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The card that the person got last. A thread keeps its intent, so a late hub
/// puts no older card back.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn card_sent(
  db: pog.Connection,
  post_id: String,
  arg_2: String,
  arg_3: String,
  surface: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The card that the person got last. A thread keeps its intent, so a late hub
-- puts no older card back.
update mattermost.post
set approval_id = $2, action_digest = $3, failed_at = null
where post_id = $1 and surface = $4 and coalesce(sending_card, $2) = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(surface))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `cards` query
/// defined in `./src/mattermost/posts/sql/cards.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CardsRow {
  CardsRow(
    post_id: String,
    channel_id: String,
    mattermost_user_id: String,
    person_id: String,
    session_id: String,
    sequence: Int,
    approval_id: String,
    action_digest: String,
  )
}

/// The cards shown to this account in this channel whose id starts so. A thread
/// `<channel>:<thread>` counts as its channel.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn cards(
  db: pog.Connection,
  mattermost_user_id: String,
  arg_2: String,
  arg_3: String,
  surface: String,
) -> Result(pog.Returned(CardsRow), pog.QueryError) {
  let decoder = {
    use post_id <- decode.field(0, decode.string)
    use channel_id <- decode.field(1, decode.string)
    use mattermost_user_id <- decode.field(2, decode.string)
    use person_id <- decode.field(3, decode.string)
    use session_id <- decode.field(4, decode.string)
    use sequence <- decode.field(5, decode.int)
    use approval_id <- decode.field(6, decode.string)
    use action_digest <- decode.field(7, decode.string)
    decode.success(CardsRow(
      post_id:,
      channel_id:,
      mattermost_user_id:,
      person_id:,
      session_id:,
      sequence:,
      approval_id:,
      action_digest:,
    ))
  }

  "-- The cards shown to this account in this channel whose id starts so. A thread
-- `<channel>:<thread>` counts as its channel.
select
  post_id,
  channel_id,
  mattermost_user_id,
  coalesce(person_id, '') as person_id,
  coalesce(session_id, '') as session_id,
  coalesce(sequence, 0) as sequence,
  coalesce(sending_card, approval_id, '') as approval_id,
  coalesce(
    case when sending_card is null then action_digest else sending_digest end,
    '') as action_digest
from mattermost.post
where surface = $4
  and mattermost_user_id = $1
  and split_part(channel_id, ':', 1) = split_part($2, ':', 1)
  and coalesce(sending_card, approval_id) is not null
  and sequence is not null
  and starts_with(coalesce(sending_card, approval_id), $3);
"
  |> pog.query
  |> pog.parameter(pog.text(mattermost_user_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(surface))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `chat_of` query
/// defined in `./src/mattermost/posts/sql/chat_of.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ChatOfRow {
  ChatOfRow(mattermost_user_id: String, channel_id: String, wrote_ms: Int)
}

/// The linked account of a person on a chat and the direct channel that it wrote
/// in last.
/// A thread `<channel>:<thread>` counts as its channel. A thread of a shared
/// channel is no direct channel: nothing personal goes there.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn chat_of(
  db: pog.Connection,
  a_surface: String,
  a_person_id: String,
) -> Result(pog.Returned(ChatOfRow), pog.QueryError) {
  let decoder = {
    use mattermost_user_id <- decode.field(0, decode.string)
    use channel_id <- decode.field(1, decode.string)
    use wrote_ms <- decode.field(2, decode.int)
    decode.success(ChatOfRow(mattermost_user_id:, channel_id:, wrote_ms:))
  }

  "-- The linked account of a person on a chat and the direct channel that it wrote
-- in last.
-- A thread `<channel>:<thread>` counts as its channel. A thread of a shared
-- channel is no direct channel: nothing personal goes there.
select
  a.mattermost_user_id,
  split_part(p.channel_id, ':', 1) as channel_id,
  (extract(epoch from p.created_at) * 1000)::bigint as wrote_ms
from mattermost.account a
join mattermost.post p
  on p.surface = a.surface and p.mattermost_user_id = a.mattermost_user_id
where a.surface = $1 and a.person_id = $2
  and not exists (
    select from mattermost.room r
    where r.room_id = split_part(p.channel_id, ':', 1)
  )
order by p.created_at desc
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(a_surface))
  |> pog.parameter(pog.text(a_person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `is_handled` query
/// defined in `./src/mattermost/posts/sql/is_handled.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type IsHandledRow {
  IsHandledRow(handled: Bool)
}

/// Whether a post was handled before.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn is_handled(
  db: pog.Connection,
  post_id: String,
  surface: String,
) -> Result(pog.Returned(IsHandledRow), pog.QueryError) {
  let decoder = {
    use handled <- decode.field(0, decode.bool)
    decode.success(IsHandledRow(handled:))
  }

  "-- Whether a post was handled before.
select exists (
  select 1 from mattermost.post where post_id = $1 and surface = $2
) as handled;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.text(surface))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Nothing is left to deliver.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_done(
  db: pog.Connection,
  post_id: String,
  surface: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Nothing is left to deliver.
update mattermost.post set done_at = clock_timestamp()
where post_id = $1 and surface = $2 and done_at is null;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.text(surface))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A cursor never goes back.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn move_cursor(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A cursor never goes back.
insert into mattermost.channel (surface, channel_id, cursor_ms)
values ($1, $2, $3)
on conflict (surface, channel_id)
do update set cursor_ms = greatest(mattermost.channel.cursor_ms, excluded.cursor_ms);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `not_taken` query
/// defined in `./src/mattermost/posts/sql/not_taken.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type NotTakenRow {
  NotTakenRow(seconds: Int)
}

/// The chat did not take what waits for this post: the card `$3`, or the answer
/// when it is empty. For how many seconds it has not. Time in which nothing was
/// tried does not count: a new count starts after a pause, longer than that of
/// a slow pass over many posts, and for another thing to send.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn not_taken(
  db: pog.Connection,
  post_id: String,
  surface: String,
  failing_card: String,
) -> Result(pog.Returned(NotTakenRow), pog.QueryError) {
  let decoder = {
    use seconds <- decode.field(0, decode.int)
    decode.success(NotTakenRow(seconds:))
  }

  "-- The chat did not take what waits for this post: the card `$3`, or the answer
-- when it is empty. For how many seconds it has not. Time in which nothing was
-- tried does not count: a new count starts after a pause, longer than that of
-- a slow pass over many posts, and for another thing to send.
update mattermost.post
set failing_since = case
    when failed_at > clock_timestamp() - interval '15 minutes'
      and failing_card = $3 then failing_since
    else clock_timestamp()
  end,
  failed_at = clock_timestamp(),
  failing_card = $3
where post_id = $1 and surface = $2
returning extract(epoch from failed_at - failing_since)::bigint as seconds;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.text(surface))
  |> pog.parameter(pog.text(failing_card))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The chat did not take message `$2`: only those before it went. Nothing
/// changes once a later one is under way.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn part_refused(
  db: pog.Connection,
  post_id: String,
  arg_2: Int,
  surface: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The chat did not take message `$2`: only those before it went. Nothing
-- changes once a later one is under way.
update mattermost.post
set sent_parts = greatest(sent_parts, $2 - 1), sending_part = 0
where post_id = $1 and surface = $3 and sending_part = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(surface))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The chat took this many messages of the result.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn part_sent(
  db: pog.Connection,
  post_id: String,
  arg_2: Int,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The chat took this many messages of the result.
update mattermost.post
set sent_parts = greatest(sent_parts, $2), failed_at = null
where post_id = $1 and surface = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `pending` query
/// defined in `./src/mattermost/posts/sql/pending.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PendingRow {
  PendingRow(
    post_id: String,
    channel_id: String,
    mattermost_user_id: String,
    person_id: String,
    session_id: String,
    sequence: Int,
    approval_id: String,
    action_digest: String,
  )
}

/// Messages of a chat whose result was not delivered yet, the oldest first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pending(
  db: pog.Connection,
  surface: String,
) -> Result(pog.Returned(PendingRow), pog.QueryError) {
  let decoder = {
    use post_id <- decode.field(0, decode.string)
    use channel_id <- decode.field(1, decode.string)
    use mattermost_user_id <- decode.field(2, decode.string)
    use person_id <- decode.field(3, decode.string)
    use session_id <- decode.field(4, decode.string)
    use sequence <- decode.field(5, decode.int)
    use approval_id <- decode.field(6, decode.string)
    use action_digest <- decode.field(7, decode.string)
    decode.success(PendingRow(
      post_id:,
      channel_id:,
      mattermost_user_id:,
      person_id:,
      session_id:,
      sequence:,
      approval_id:,
      action_digest:,
    ))
  }

  "-- Messages of a chat whose result was not delivered yet, the oldest first.
select
  post_id,
  channel_id,
  mattermost_user_id,
  coalesce(person_id, '') as person_id,
  coalesce(session_id, '') as session_id,
  coalesce(sequence, 0) as sequence,
  coalesce(sending_card, approval_id, '') as approval_id,
  coalesce(
    case when sending_card is null then action_digest else sending_digest end,
    '') as action_digest
from mattermost.post
where surface = $1 and done_at is null and sequence is not null
order by created_at, post_id;
"
  |> pog.query
  |> pog.parameter(pog.text(surface))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_cursor` query
/// defined in `./src/mattermost/posts/sql/read_cursor.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadCursorRow {
  ReadCursorRow(cursor_ms: Int)
}

/// Nothing before the floor of a restore is read, also in a new channel.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_cursor(
  db: pog.Connection,
  surface: String,
  arg_2: String,
) -> Result(pog.Returned(ReadCursorRow), pog.QueryError) {
  let decoder = {
    use cursor_ms <- decode.field(0, decode.int)
    decode.success(ReadCursorRow(cursor_ms:))
  }

  "-- Nothing before the floor of a restore is read, also in a new channel.
select greatest(
  coalesce((
    select cursor_ms from mattermost.channel
    where surface = $1 and channel_id = $2), 0),
  coalesce((select floor_ms from mattermost.restored), 0)
) as cursor_ms;
"
  |> pog.query
  |> pog.parameter(pog.text(surface))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `sending_card` query
/// defined in `./src/mattermost/posts/sql/sending_card.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SendingCardRow {
  SendingCardRow(post_id: String)
}

/// A card is about to go into a thread. No row unless `$2` is still the card
/// that was read with the post.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sending_card(
  db: pog.Connection,
  post_id: String,
  arg_2: String,
  arg_3: String,
  sending_digest: String,
  surface: String,
) -> Result(pog.Returned(SendingCardRow), pog.QueryError) {
  let decoder = {
    use post_id <- decode.field(0, decode.string)
    decode.success(SendingCardRow(post_id:))
  }

  "-- A card is about to go into a thread. No row unless `$2` is still the card
-- that was read with the post.
update mattermost.post set sending_card = $3, sending_digest = $4
where post_id = $1 and surface = $5
  and coalesce(sending_card, approval_id, '') = $2
returning post_id;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(sending_digest))
  |> pog.parameter(pog.text(surface))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `sending_part` query
/// defined in `./src/mattermost/posts/sql/sending_part.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SendingPartRow {
  SendingPartRow(post_id: String)
}

/// A message of the result is about to go into a thread. No row while another
/// hub has it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sending_part(
  db: pog.Connection,
  post_id: String,
  sending_part: Int,
  surface: String,
) -> Result(pog.Returned(SendingPartRow), pog.QueryError) {
  let decoder = {
    use post_id <- decode.field(0, decode.string)
    decode.success(SendingPartRow(post_id:))
  }

  "-- A message of the result is about to go into a thread. No row while another
-- hub has it.
update mattermost.post set sending_part = $2
where post_id = $1 and surface = $3 and greatest(sent_parts, sending_part) < $2
returning post_id;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.int(sending_part))
  |> pog.parameter(pog.text(surface))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `sent_parts` query
/// defined in `./src/mattermost/posts/sql/sent_parts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SentPartsRow {
  SentPartsRow(sent_parts: Int)
}

/// How many messages of the result are not to be sent: they went to the chat,
/// or may have gone into a thread.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn sent_parts(
  db: pog.Connection,
  post_id: String,
  arg_2: String,
) -> Result(pog.Returned(SentPartsRow), pog.QueryError) {
  let decoder = {
    use sent_parts <- decode.field(0, decode.int)
    decode.success(SentPartsRow(sent_parts:))
  }

  "-- How many messages of the result are not to be sent: they went to the chat,
-- or may have gone into a thread.
select greatest(sent_parts, sending_part) as sent_parts from mattermost.post where post_id = $1 and surface = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(post_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
