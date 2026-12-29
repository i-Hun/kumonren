//// Where the answers to a chat of Teams go.

import gleam/option.{type Option, None, Some}
import gleam/result
import mattermost/ports.{type Failure}
import mattermost/postgres as shared
import mattermost/teams/sql
import pog
import storage

/// The conversation of a channel and the server that takes its messages.
pub type Address {
  Address(conversation: String, service_url: String)
}

pub fn keep(
  database: pog.Connection,
  channel_id: String,
  address: Address,
) -> Result(Nil, Failure) {
  shared.query(
    storage.write(database, sql.keep_address(
      _,
      channel_id,
      address.conversation,
      address.service_url,
    )),
  )
  |> result.replace(Nil)
}

/// `None` is a channel that never wrote.
pub fn find(
  database: pog.Connection,
  channel_id: String,
) -> Result(Option(Address), Failure) {
  use returned <- result.map(shared.query(sql.address(database, channel_id)))
  case returned.rows {
    [row, ..] -> Some(Address(row.conversation_id, row.service_url))
    [] -> None
  }
}
