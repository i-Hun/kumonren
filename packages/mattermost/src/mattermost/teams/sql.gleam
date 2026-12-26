//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/teams/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `address` query
/// defined in `./src/mattermost/teams/sql/address.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AddressRow {
  AddressRow(conversation_id: String, service_url: String)
}

/// The conversation of a channel and the server that takes its messages.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn address(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(AddressRow), pog.QueryError) {
  let decoder = {
    use conversation_id <- decode.field(0, decode.string)
    use service_url <- decode.field(1, decode.string)
    decode.success(AddressRow(conversation_id:, service_url:))
  }

  "-- The conversation of a channel and the server that takes its messages.
select conversation_id, service_url
from mattermost.teams_conversation
where channel_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Where the answers to a chat go. Teams may name another server later.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_address(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Where the answers to a chat go. Teams may name another server later.
insert into mattermost.teams_conversation
  (channel_id, conversation_id, service_url)
values ($1, $2, $3)
on conflict (channel_id) do update set service_url = excluded.service_url;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
