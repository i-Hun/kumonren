//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/whatsapp/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `chat` query
/// defined in `./src/mattermost/whatsapp/sql/chat.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ChatRow {
  ChatRow(phone: String, is_open: Bool)
}

/// Where to write, and whether the account wrote less than `$2` milliseconds ago.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn chat(
  db: pog.Connection,
  arg_1: String,
  arg_2: Int,
) -> Result(pog.Returned(ChatRow), pog.QueryError) {
  let decoder = {
    use phone <- decode.field(0, decode.string)
    use is_open <- decode.field(1, decode.bool)
    decode.success(ChatRow(phone:, is_open:))
  }

  "-- Where to write, and whether the account wrote less than `$2` milliseconds ago.
select
  phone,
  written_ms
    > (extract(epoch from clock_timestamp()) * 1000)::bigint - $2::bigint
    as is_open
from mattermost.whatsapp_chat
where channel_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `claim_notice` query
/// defined in `./src/mattermost/whatsapp/sql/claim_notice.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ClaimNoticeRow {
  ClaimNoticeRow(channel_id: String)
}

/// One template for one silence: the row comes back to the one who may send it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn claim_notice(
  db: pog.Connection,
  channel_id: String,
) -> Result(pog.Returned(ClaimNoticeRow), pog.QueryError) {
  let decoder = {
    use channel_id <- decode.field(0, decode.string)
    decode.success(ClaimNoticeRow(channel_id:))
  }

  "-- One template for one silence: the row comes back to the one who may send it.
update mattermost.whatsapp_chat set told_ms = written_ms
where channel_id = $1 and told_ms < written_ms
returning channel_id;
"
  |> pog.query
  |> pog.parameter(pog.text(channel_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The template did not go out: a later pass may send it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn drop_notice(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The template did not go out: a later pass may send it.
update mattermost.whatsapp_chat set told_ms = 0 where channel_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The account wrote: the bot may answer for 24 hours, and nothing is held back.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn heard(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The account wrote: the bot may answer for 24 hours, and nothing is held back.
insert into mattermost.whatsapp_chat as kept (channel_id, phone, written_ms)
values ($1, $2, $3)
on conflict (channel_id) do update set
  phone = coalesce(nullif(excluded.phone, ''), kept.phone),
  written_ms = greatest(kept.written_ms, excluded.written_ms),
  held = case when excluded.written_ms > kept.written_ms then '' else kept.held end,
  held_ms = case
    when excluded.written_ms > kept.written_ms then 0
    else kept.held_ms
  end;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A message of the bot waits for the account to write. The time is that of the
/// first one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_back(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A message of the bot waits for the account to write. The time is that of the
-- first one.
update mattermost.whatsapp_chat set
  held = 'reply_window',
  held_ms = case
    when held = 'reply_window' then held_ms
    else (extract(epoch from clock_timestamp()) * 1000)::bigint
  end
where channel_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `of_person` query
/// defined in `./src/mattermost/whatsapp/sql/of_person.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OfPersonRow {
  OfPersonRow(held: String, held_ms: Int)
}

/// What did not arrive at the account that this person linked.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn of_person(
  db: pog.Connection,
  account_person_id: String,
) -> Result(pog.Returned(OfPersonRow), pog.QueryError) {
  let decoder = {
    use held <- decode.field(0, decode.string)
    use held_ms <- decode.field(1, decode.int)
    decode.success(OfPersonRow(held:, held_ms:))
  }

  "-- What did not arrive at the account that this person linked.
select chat.held, chat.held_ms
from mattermost.account as account
join mattermost.whatsapp_chat as chat
  on chat.channel_id = account.mattermost_user_id
where account.person_id = $1 and chat.held <> '';
"
  |> pog.query
  |> pog.parameter(pog.text(account_person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// WhatsApp said after it took a message that it did not deliver it. It names the
/// account by its id (`$1`) or by its number (`$2`).
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn refused(
  db: pog.Connection,
  channel_id: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- WhatsApp said after it took a message that it did not deliver it. It names the
-- account by its id (`$1`) or by its number (`$2`).
update mattermost.whatsapp_chat set
  held = $3,
  held_ms = (extract(epoch from clock_timestamp()) * 1000)::bigint
where channel_id = $1 or (phone <> '' and phone = $2);
"
  |> pog.query
  |> pog.parameter(pog.text(channel_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
