//// The websocket of Socket Mode: over it Slack delivers what people write to
//// the bot, so Slack needs no way into the hub. One connection is
//// open, the next one is opened before it is old, and a new one when it ends.
//// A crash of a connection costs that connection, not the hub.

import gleam/erlang/process.{type ExitMessage, type Pid, type Selector}
import gleam/http/request
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import mattermost
import pog
import stratus
import wisp

/// Nothing says that a connection is silently broken, so none stays for long.
const max_age_ms = 300_000

/// Before a connection that ended is opened again. Slack repeats what was not
/// acknowledged.
const again_ms = 5000

pub fn supervised(
  database: pog.Connection,
  app_token: String,
) -> supervision.ChildSpecification(Nil) {
  let open = fn() {
    mattermost.slack_open(app_token)
    |> result.map_error(fn(failure) {
      NotOpened(mattermost.api_failure_to_string(failure))
    })
  }
  supervision.worker(fn() { start(database, open, max_age_ms:, again_ms:) })
}

/// Why there is no websocket, in words for the log.
pub type NotOpened {
  NotOpened(reason: String)
}

/// What a connection needs; `open` gives the address of a new websocket.
type Link {
  Link(
    database: pog.Connection,
    open: fn() -> Result(String, NotOpened),
    parent: Pid,
    exits: Selector(ExitMessage),
    max_age_ms: Int,
    again_ms: Int,
  )
}

/// Runs until the process that started it ends it.
pub fn start(
  database: pog.Connection,
  open: fn() -> Result(String, NotOpened),
  max_age_ms max_age_ms: Int,
  again_ms again_ms: Int,
) -> actor.StartResult(Nil) {
  let parent = process.self()
  let pid =
    process.spawn(fn() {
      // A connection that ends or crashes is a message here.
      process.trap_exits(True)
      let exits =
        process.new_selector()
        |> process.select_trapped_exits(fn(exit) { exit })
      connect(Link(database:, open:, parent:, exits:, max_age_ms:, again_ms:))
    })
  Ok(actor.Started(pid, Nil))
}

fn connect(link: Link) -> Nil {
  case dial(link) {
    Ok(connection) -> hold(link, connection)
    Error(NotOpened(reason:)) -> {
      wisp.log_warning("slack: no connection: " <> reason)
      pause(link)
    }
  }
}

/// Waits, unless the hub ends this meanwhile, and connects again.
fn pause(link: Link) -> Nil {
  case process.selector_receive(link.exits, link.again_ms) {
    Ok(exit) if exit.pid == link.parent -> Nil
    Ok(_) -> pause(link)
    Error(Nil) -> connect(link)
  }
}

fn hold(link: Link, connection: Pid) -> Nil {
  case process.selector_receive(link.exits, link.max_age_ms) {
    Ok(exit) if exit.pid == link.parent -> process.kill(connection)
    Ok(exit) if exit.pid == connection -> pause(link)
    // An older connection, or one that was not made.
    Ok(_) -> hold(link, connection)
    // The next one is open before this one closes.
    Error(Nil) ->
      case dial(link) {
        Ok(next) -> {
          process.kill(connection)
          hold(link, next)
        }
        Error(NotOpened(reason:)) -> {
          wisp.log_warning("slack: no new connection: " <> reason)
          hold(link, connection)
        }
      }
  }
}

fn dial(link: Link) -> Result(Pid, NotOpened) {
  use address <- result.try(link.open())
  // `request` reads the schemes of HTTP only.
  let address = case address {
    "wss://" <> rest -> "https://" <> rest
    "ws://" <> rest -> "http://" <> rest
    _ -> address
  }
  use request <- result.try(
    request.to(address)
    |> result.replace_error(NotOpened("an unexpected address")),
  )
  stratus.new(request:, state: Nil)
  |> stratus.on_message(fn(state, message, connection) {
    case message {
      stratus.Text(frame) -> hear(link.database, connection, state, frame)
      stratus.Binary(_) | stratus.User(_) -> stratus.continue(state)
    }
  })
  |> stratus.start
  |> result.map(fn(started) { started.pid })
  |> result.replace_error(NotOpened("the websocket was not opened"))
}

/// The acknowledgement goes out after the message is stored.
fn hear(
  database: pog.Connection,
  connection: stratus.Connection,
  state: Nil,
  frame: String,
) -> stratus.Next(Nil, message) {
  case mattermost.slack_receive(database, frame) {
    Ok(heard) -> {
      case heard.reply {
        Some(reply) ->
          case stratus.send_text_message(connection, reply) {
            Ok(Nil) -> Nil
            Error(reason) ->
              wisp.log_warning("slack: not sent: " <> string.inspect(reason))
          }
        None -> Nil
      }
      case heard.closing {
        True -> stratus.stop()
        False -> stratus.continue(state)
      }
    }
    Error(reason) -> {
      wisp.log_warning(
        "slack: a frame was not taken: " <> string.inspect(reason),
      )
      stratus.continue(state)
    }
  }
}
