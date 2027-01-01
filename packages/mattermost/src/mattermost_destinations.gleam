//// The threads where the output of a team may be posted. A destination is one
//// thread of one room for one team, and it says nothing about mentions.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mattermost.{type Failure}
import mattermost/destinations/postgres
import mattermost_rooms as rooms
import pog

pub type Destination {
  Destination(
    id: String,
    /// The word of its chat, as `mattermost.conversation` gives it.
    surface: String,
    room: String,
    root: String,
    team: String,
    /// Empty once the bot is not told of the room any more.
    room_name: String,
  )
}

/// The longest id of a thread.
const root_limit = 64

pub type NotAdded {
  /// The bot is in no such room.
  UnknownRoom
  /// A chat that cannot post into a thread.
  UnsupportedChat
  InvalidThread
  NotStored(Failure)
}

/// Adds the thread of a room that the bot is in, and gives its id. A repeat
/// gives the id of the one that is there.
pub fn add(
  database: pog.Connection,
  id id: String,
  room room: String,
  root root: String,
  team team: String,
  added_by added_by: String,
) -> Result(String, NotAdded) {
  let forbidden = [" ", "\t", "\n", "\r", "\u{a0}", ":"]
  case
    root == ""
    || string.length(root) > root_limit
    || list.any(forbidden, string.contains(root, _))
  {
    True -> Error(InvalidThread)
    False -> {
      use known <- result.try(
        rooms.list(database) |> result.map_error(NotStored),
      )
      case list.find(known, fn(found) { found.id == room }) {
        Error(Nil) -> Error(UnknownRoom)
        Ok(found) ->
          case supported(found.surface) {
            False -> Error(UnsupportedChat)
            True ->
              postgres.add(
                database,
                id,
                found.surface,
                room,
                root,
                team,
                added_by,
              )
              |> result.map_error(NotStored)
          }
      }
    }
  }
}

fn supported(surface: String) -> Bool {
  surface == mattermost.conversation(mattermost.on_mattermost)
  || surface == mattermost.conversation(mattermost.on_slack)
}

/// The oldest first; those of one team when it is given.
pub fn list(
  database: pog.Connection,
  team: Option(String),
) -> Result(List(Destination), Failure) {
  use found <- result.map(postgres.list(database, "", option.unwrap(team, "")))
  list.map(found, destination)
}

pub fn find(
  database: pog.Connection,
  id: String,
) -> Result(Option(Destination), Failure) {
  case id {
    "" -> Ok(None)
    _ -> {
      use found <- result.map(postgres.list(database, id, ""))
      case found {
        [row, ..] -> Some(destination(row))
        [] -> None
      }
    }
  }
}

fn destination(
  row: #(String, String, String, String, String, String),
) -> Destination {
  let #(id, surface, room, root, team, room_name) = row
  Destination(id:, surface:, room:, root:, team:, room_name:)
}

/// `False` when there is none.
pub fn remove(database: pog.Connection, id: String) -> Result(Bool, Failure) {
  postgres.remove(database, id)
}
