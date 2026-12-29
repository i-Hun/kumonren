//// Slice: after a new session, what was written while no session held is read
//// from the history of the channels. What is there already is kept once.

import gleam/int
import gleam/list
import gleam/result
import mattermost/discord/protocol
import mattermost/discord/receive
import mattermost/discord/web
import mattermost/ports.{type Failure}
import mattermost/rest
import pog

/// How many pages of 100 messages one channel is read for.
const pages = 10

/// Why something was not read again.
pub type NotCaughtUp {
  NotAsked(rest.Failure)
  NotKept(Failure)
}

/// Reads every channel from no earlier than the time that it names, nor than
/// `floor_ms`. A channel that fails holds up no other; the answer names the
/// failures.
pub fn run(
  database: pog.Connection,
  hosts: web.Hosts,
  token: String,
  channels: List(#(String, Int)),
  floor_ms floor_ms: Int,
) -> List(NotCaughtUp) {
  use #(channel, since_ms) <- list.filter_map(channels)
  case web.number(channel) {
    // A channel of another chat that the installation had before.
    Error(web.NotNumber) -> Error(Nil)
    Ok(_) -> {
      let after = receive.first_id_at(int.max(since_ms, floor_ms))
      case read(database, hosts, token, channel, after, floor_ms, pages) {
        Ok(Nil) -> Error(Nil)
        Error(failure) -> Ok(failure)
      }
    }
  }
}

fn read(
  database: pog.Connection,
  hosts: web.Hosts,
  token: String,
  channel: String,
  after: Int,
  floor_ms: Int,
  left: Int,
) -> Result(Nil, NotCaughtUp) {
  use found <- result.try(
    web.history(hosts, token, channel, after, protocol.created())
    |> result.map_error(NotAsked),
  )
  // Discord lists the newest first; they wait in the order of writing.
  let found = list.sort(found, fn(a, b) { int.compare(a.0, b.0) })
  use newest <- result.try(
    list.try_fold(found, after, fn(_, one) {
      use _ <- result.map(
        receive.keep(database, one.1, floor_ms:) |> result.map_error(NotKept),
      )
      one.0
    }),
  )
  case list.length(found) == 100 && left > 1 {
    True -> read(database, hosts, token, channel, newest, floor_ms, left - 1)
    False -> Ok(Nil)
  }
}
