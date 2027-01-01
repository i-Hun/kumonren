//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/rooms/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Marks the conversation of a sender in a thread as shared. The first one stays.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_thread(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Marks the conversation of a sender in a thread as shared. The first one stays.
insert into mattermost.thread (session_id, room_id, root_id, person_id)
values ($1, $2, $3, $4)
on conflict (room_id, root_id, person_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `allow` query
/// defined in `./src/mattermost/rooms/sql/allow.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AllowRow {
  AllowRow(room_id: String)
}

/// Allows a channel, or changes its team. A repeat keeps the time of the yes.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn allow(
  db: pog.Connection,
  room_id: String,
  arg_2: String,
) -> Result(pog.Returned(AllowRow), pog.QueryError) {
  let decoder = {
    use room_id <- decode.field(0, decode.string)
    decode.success(AllowRow(room_id:))
  }

  "-- Allows a channel, or changes its team. A repeat keeps the time of the yes.
update mattermost.room
set
  allowed_since_ms = coalesce(
    allowed_since_ms,
    (extract(epoch from clock_timestamp()) * 1000)::bigint),
  team_id = nullif($2, '')
where room_id = $1 and present
returning room_id;
"
  |> pog.query
  |> pog.parameter(pog.text(room_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The chat accepted the message that shows the card: it may be answered.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn card_shown(
  db: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The chat accepted the message that shows the card: it may be answered.
update mattermost.pending_card set shown_at = clock_timestamp()
where session_id = $1 and turn_id = $2 and sending;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The chat surely did not take the message: it is sent again later.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn card_unsent(
  db: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The chat surely did not take the message: it is sent again later.
update mattermost.pending_card set sending = false
where session_id = $1 and turn_id = $2 and shown_at is null;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `channels_of` query
/// defined in `./src/mattermost/rooms/sql/channels_of.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ChannelsOfRow {
  ChannelsOfRow(session_id: String, name: String)
}

/// The channels of these conversations. One that is not shared is not in the
/// answer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn channels_of(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ChannelsOfRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    decode.success(ChannelsOfRow(session_id:, name:))
  }

  "-- The channels of these conversations. One that is not shared is not in the
-- answer.
select t.session_id, coalesce(r.name, t.room_id) as name
from mattermost.thread t
left join mattermost.room r on r.room_id = t.room_id
where t.session_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `disallow` query
/// defined in `./src/mattermost/rooms/sql/disallow.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DisallowRow {
  DisallowRow(room_id: String)
}

/// A channel is read no more.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn disallow(
  db: pog.Connection,
  room_id: String,
) -> Result(pog.Returned(DisallowRow), pog.QueryError) {
  let decoder = {
    use room_id <- decode.field(0, decode.string)
    decode.success(DisallowRow(room_id:))
  }

  "-- A channel is read no more.
update mattermost.room
set allowed_since_ms = null, team_id = null, files = false, approval = false
where room_id = $1 and present
returning room_id;
"
  |> pog.query
  |> pog.parameter(pog.text(room_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The card of a conversation waits no more.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_card(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The card of a conversation waits no more.
delete from mattermost.pending_card where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A turn that did not succeed offers no card.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_turn_card(
  db: pog.Connection,
  session_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A turn that did not succeed offers no card.
delete from mattermost.pending_card where session_id = $1 and turn_id = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_card` query
/// defined in `./src/mattermost/rooms/sql/find_card.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindCardRow {
  FindCardRow(
    turn_id: String,
    team_id: String,
    title: String,
    description: String,
    shown_ms: Int,
    expired: Bool,
  )
}

/// The card that waits in a conversation. It waits for one hour. `shown_ms` is
/// -1 while the chat has not accepted the message that shows it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_card(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindCardRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use team_id <- decode.field(1, decode.string)
    use title <- decode.field(2, decode.string)
    use description <- decode.field(3, decode.string)
    use shown_ms <- decode.field(4, decode.int)
    use expired <- decode.field(5, decode.bool)
    decode.success(FindCardRow(
      turn_id:,
      team_id:,
      title:,
      description:,
      shown_ms:,
      expired:,
    ))
  }

  "-- The card that waits in a conversation. It waits for one hour. `shown_ms` is
-- -1 while the chat has not accepted the message that shows it.
select turn_id, team_id, title, description,
  coalesce((extract(epoch from shown_at) * 1000)::bigint, -1) as shown_ms,
  made_at < statement_timestamp() - interval '1 hour' as expired
from mattermost.pending_card
where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_thread` query
/// defined in `./src/mattermost/rooms/sql/find_thread.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindThreadRow {
  FindThreadRow(session_id: String)
}

/// The conversation of a sender in a thread.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_thread(
  db: pog.Connection,
  room_id: String,
  root_id: String,
  arg_3: String,
) -> Result(pog.Returned(FindThreadRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(FindThreadRow(session_id:))
  }

  "-- The conversation of a sender in a thread.
select session_id from mattermost.thread
where room_id = $1 and root_id = $2 and person_id = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(room_id))
  |> pog.parameter(pog.text(root_id))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `gone` query
/// defined in `./src/mattermost/rooms/sql/gone.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type GoneRow {
  GoneRow(room_id: String)
}

/// The bot is not a member of any other channel of this chat. Losing one forgets the yes.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn gone(
  db: pog.Connection,
  arg_1: List(String),
  surface: String,
) -> Result(pog.Returned(GoneRow), pog.QueryError) {
  let decoder = {
    use room_id <- decode.field(0, decode.string)
    decode.success(GoneRow(room_id:))
  }

  "-- The bot is not a member of any other channel of this chat. Losing one forgets the yes.
update mattermost.room
set present = false, allowed_since_ms = null, team_id = null, files = false,
  approval = false
where surface = $2 and present and not (room_id = any($1::text[]))
returning room_id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(surface))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `intend_card` query
/// defined in `./src/mattermost/rooms/sql/intend_card.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type IntendCardRow {
  IntendCardRow(title: String, description: String)
}

/// The message that shows the card of this turn is about to be sent, once.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn intend_card(
  db: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(pog.Returned(IntendCardRow), pog.QueryError) {
  let decoder = {
    use title <- decode.field(0, decode.string)
    use description <- decode.field(1, decode.string)
    decode.success(IntendCardRow(title:, description:))
  }

  "-- The message that shows the card of this turn is about to be sent, once.
update mattermost.pending_card set sending = true
where session_id = $1 and turn_id = $2 and not sending
returning title, description;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `leave` query
/// defined in `./src/mattermost/rooms/sql/leave.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LeaveRow {
  LeaveRow(room_id: String)
}

/// Losing this membership forgets the yes, without changing other rooms.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn leave(
  db: pog.Connection,
  room_id: String,
) -> Result(pog.Returned(LeaveRow), pog.QueryError) {
  let decoder = {
    use room_id <- decode.field(0, decode.string)
    decode.success(LeaveRow(room_id:))
  }

  "-- Losing this membership forgets the yes, without changing other rooms.
update mattermost.room
set present = false, allowed_since_ms = null, team_id = null, files = false,
  approval = false
where room_id = $1 and present
returning room_id;
"
  |> pog.query
  |> pog.parameter(pog.text(room_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_rooms` query
/// defined in `./src/mattermost/rooms/sql/list_rooms.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListRoomsRow {
  ListRoomsRow(
    room_id: String,
    name: String,
    private: Bool,
    allowed: Bool,
    team_id: Option(String),
    surface: String,
    files: Bool,
    approval: Bool,
  )
}

/// The channels that the bot is in.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_rooms(
  db: pog.Connection,
) -> Result(pog.Returned(ListRoomsRow), pog.QueryError) {
  let decoder = {
    use room_id <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use private <- decode.field(2, decode.bool)
    use allowed <- decode.field(3, decode.bool)
    use team_id <- decode.field(4, decode.optional(decode.string))
    use surface <- decode.field(5, decode.string)
    use files <- decode.field(6, decode.bool)
    use approval <- decode.field(7, decode.bool)
    decode.success(ListRoomsRow(
      room_id:,
      name:,
      private:,
      allowed:,
      team_id:,
      surface:,
      files:,
      approval:,
    ))
  }

  "-- The channels that the bot is in.
select room_id, name, private, allowed_since_ms is not null as allowed, team_id,
  surface, files, approval
from mattermost.room
where present
order by name, room_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_sharing` query
/// defined in `./src/mattermost/rooms/sql/lock_sharing.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockSharingRow {
  LockSharingRow(only_row: Bool)
}

/// The lock order is sharing, then room, then the queued or recent posts.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_sharing(
  db: pog.Connection,
) -> Result(pog.Returned(LockSharingRow), pog.QueryError) {
  let decoder = {
    use only_row <- decode.field(0, decode.bool)
    decode.success(LockSharingRow(only_row:))
  }

  "-- The lock order is sharing, then room, then the queued or recent posts.
select only_row from mattermost.sharing where only_row for share;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `open_room` query
/// defined in `./src/mattermost/rooms/sql/open_room.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OpenRoomRow {
  OpenRoomRow(since_ms: Int, team_id: String, files: Bool, approval: Bool)
}

/// A channel that may be read now: shared chats are on and it is allowed.
/// Nothing written before both is answered.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn open_room(
  db: pog.Connection,
  r_oom_id: String,
) -> Result(pog.Returned(OpenRoomRow), pog.QueryError) {
  let decoder = {
    use since_ms <- decode.field(0, decode.int)
    use team_id <- decode.field(1, decode.string)
    use files <- decode.field(2, decode.bool)
    use approval <- decode.field(3, decode.bool)
    decode.success(OpenRoomRow(since_ms:, team_id:, files:, approval:))
  }

  "-- A channel that may be read now: shared chats are on and it is allowed.
-- Nothing written before both is answered.
select
  greatest(s.enabled_since_ms, r.allowed_since_ms) as since_ms,
  coalesce(r.team_id, '') as team_id,
  r.files,
  r.approval
from mattermost.room r
cross join mattermost.sharing s
where r.room_id = $1
  and r.present
  and r.allowed_since_ms is not null
  and s.enabled_since_ms is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(r_oom_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `propose_card` query
/// defined in `./src/mattermost/rooms/sql/propose_card.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ProposeCardRow {
  ProposeCardRow(session_id: String)
}

/// Keeps the card of a conversation, only while its channel still asks for a yes.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn propose_card(
  db: pog.Connection,
  arg_1: String,
  r_oom_id: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
) -> Result(pog.Returned(ProposeCardRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(ProposeCardRow(session_id:))
  }

  "-- Keeps the card of a conversation, only while its channel still asks for a yes.
insert into mattermost.pending_card (
  session_id, room_id, turn_id, team_id, title, description
)
select $1, r.room_id, $3, $4, $5, $6
from mattermost.room r
cross join mattermost.sharing s
where r.room_id = $2
  and r.present
  and r.allowed_since_ms is not null
  and r.approval
  and s.enabled_since_ms is not null
on conflict (session_id) do update set
  room_id = excluded.room_id, turn_id = excluded.turn_id,
  team_id = excluded.team_id, title = excluded.title,
  description = excluded.description, made_at = excluded.made_at,
  sending = false, shown_at = null
returning session_id;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(r_oom_id))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// No card waits in a channel that is read no more.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn purge_cards(
  db: pog.Connection,
  arg_1: Bool,
  arg_2: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- No card waits in a channel that is read no more.
delete from mattermost.pending_card where $1 or room_id = any($2::text[]);
"
  |> pog.query
  |> pog.parameter(pog.bool(arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `purge_pushed` query
/// defined in `./src/mattermost/rooms/sql/purge_pushed.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn purge_pushed(
  db: pog.Connection,
  arg_1: Bool,
  arg_2: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "with mentions as (
  delete from mattermost.pushed_mention
  where $1::boolean or room_id = any($2::text[])
)
delete from mattermost.telegram_recent
where $1::boolean or room_id = any($2::text[]);
"
  |> pog.query
  |> pog.parameter(pog.bool(arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_sharing` query
/// defined in `./src/mattermost/rooms/sql/read_sharing.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadSharingRow {
  ReadSharingRow(enabled_since_ms: Option(Int))
}

/// Since when shared chats are on.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_sharing(
  db: pog.Connection,
) -> Result(pog.Returned(ReadSharingRow), pog.QueryError) {
  let decoder = {
    use enabled_since_ms <- decode.field(0, decode.optional(decode.int))
    decode.success(ReadSharingRow(enabled_since_ms:))
  }

  "-- Since when shared chats are on.
select enabled_since_ms from mattermost.sharing where enabled_since_ms is not null;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A channel of a chat that the bot is a member of.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn see(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Bool,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A channel of a chat that the bot is a member of.
insert into mattermost.room (room_id, name, private, surface)
values ($1, $2, $3, $4)
on conflict (room_id) do update
set name = excluded.name, private = excluded.private, present = true
where room.surface = excluded.surface
  and (room.name, room.private, room.present)
    is distinct from (excluded.name, excluded.private, true);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.bool(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `set_approval` query
/// defined in `./src/mattermost/rooms/sql/set_approval.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SetApprovalRow {
  SetApprovalRow(room_id: String)
}

/// Whether a card waits for a yes in an allowed channel. Off voids what waits.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_approval(
  db: pog.Connection,
  room_id: String,
  approval: Bool,
) -> Result(pog.Returned(SetApprovalRow), pog.QueryError) {
  let decoder = {
    use room_id <- decode.field(0, decode.string)
    decode.success(SetApprovalRow(room_id:))
  }

  "-- Whether a card waits for a yes in an allowed channel. Off voids what waits.
with changed as (
  update mattermost.room set approval = $2
  where room_id = $1 and present and allowed_since_ms is not null
  returning room_id
), voided as (
  delete from mattermost.pending_card
  where not $2 and room_id in (select room_id from changed)
)
select room_id from changed;
"
  |> pog.query
  |> pog.parameter(pog.text(room_id))
  |> pog.parameter(pog.bool(approval))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `set_files` query
/// defined in `./src/mattermost/rooms/sql/set_files.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SetFilesRow {
  SetFilesRow(room_id: String)
}

/// Whether the model reads the files of a mention in an allowed channel.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_files(
  db: pog.Connection,
  room_id: String,
  files: Bool,
) -> Result(pog.Returned(SetFilesRow), pog.QueryError) {
  let decoder = {
    use room_id <- decode.field(0, decode.string)
    decode.success(SetFilesRow(room_id:))
  }

  "-- Whether the model reads the files of a mention in an allowed channel.
update mattermost.room set files = $2
where room_id = $1 and present and allowed_since_ms is not null
returning room_id;
"
  |> pog.query
  |> pog.parameter(pog.text(room_id))
  |> pog.parameter(pog.bool(files))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Turns shared chats on or off. A repeat keeps the time.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_sharing(
  db: pog.Connection,
  arg_1: Bool,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Turns shared chats on or off. A repeat keeps the time.
insert into mattermost.sharing (only_row, enabled_since_ms)
values (
  true,
  case when $1::boolean
    then (extract(epoch from clock_timestamp()) * 1000)::bigint
  end)
on conflict (only_row) do update
set enabled_since_ms = case
  when $1::boolean
    then coalesce(mattermost.sharing.enabled_since_ms, excluded.enabled_since_ms)
end;
"
  |> pog.query
  |> pog.parameter(pog.bool(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `thread_of` query
/// defined in `./src/mattermost/rooms/sql/thread_of.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ThreadOfRow {
  ThreadOfRow(room_id: String, root_id: String, person_id: String, linked: Bool)
}

/// The thread of a shared conversation, and whether its sender still has a link.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn thread_of(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ThreadOfRow), pog.QueryError) {
  let decoder = {
    use room_id <- decode.field(0, decode.string)
    use root_id <- decode.field(1, decode.string)
    use person_id <- decode.field(2, decode.string)
    use linked <- decode.field(3, decode.bool)
    decode.success(ThreadOfRow(room_id:, root_id:, person_id:, linked:))
  }

  "-- The thread of a shared conversation, and whether its sender still has a link.
select
  t.room_id,
  t.root_id,
  t.person_id,
  exists (
    select from mattermost.account a
    join mattermost.room r on r.surface = a.surface
    where a.person_id = t.person_id and r.room_id = t.room_id
  ) as linked
from mattermost.thread t
where t.session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
