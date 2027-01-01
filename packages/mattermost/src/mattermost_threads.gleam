//// A public file of the mattermost module for who meets a conversation outside
//// its chat: does it belong to a shared thread, and of which channel.

import gleam/dict.{type Dict}
import gleam/result
import mattermost/ports
import mattermost/rooms/postgres
import pog
import storage

/// The name of the channel of each of these conversations that belongs to a
/// shared thread. The others are not in the answer. A conversation has its
/// thread before its first message, and never changes it.
pub fn channels(
  database: pog.Connection,
  session_ids: List(String),
) -> Result(Dict(String, String), storage.Failure) {
  postgres.channels_of(database, session_ids)
  |> result.map(dict.from_list)
  |> result.map_error(fn(failure) {
    case failure {
      ports.Unavailable -> storage.Unavailable
      ports.Defect(detail:) -> storage.Defect(detail)
    }
  })
}
