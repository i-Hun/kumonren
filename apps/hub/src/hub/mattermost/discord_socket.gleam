//// The websocket of the Gateway of Discord: over it Discord delivers what people
//// write to the bot, so Discord needs no way into the hub. The hub
//// says at the pace that Discord asks for that it is there, and resumes the
//// session after a connection ends. A crash of a connection costs that
//// connection, not the hub.

import ffi
import gleam/erlang/process.{
  type ExitMessage, type Pid, type Selector, type Subject,
}
import gleam/http/request
import gleam/int
import gleam/list
import gleam/option.{Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import mattermost.{type DiscordHosts}
import mattermost_discord.{type Session}
import pog
import stratus
import wisp

/// The waits between connections.
pub type Waits {
  Waits(
    /// Before the first new try; each failure in a row doubles it.
    again_ms: Int,
    /// The longest wait. Discord takes a token away after 1000 new sessions a
    /// day, so a connection that keeps failing has to be rare.
    longest_ms: Int,
    /// A connection that ran this long was no failure.
    stable_ms: Int,
    /// Discord says at once how often to beat; a connection that does not is
    /// broken.
    hello_ms: Int,
  )
}

const waits = Waits(1000, 300_000, 60_000, 30_000)

pub fn supervised(
  database: pog.Connection,
  token: String,
) -> supervision.ChildSpecification(Nil) {
  let hosts = mattermost.discord_hosts
  supervision.worker(fn() { start(database, hosts, token, waits) })
}

/// What a connection tells the process that opened it.
type Told {
  /// What the next connection goes on from.
  Kept(Session)
  Live
}

type Link {
  Link(
    database: pog.Connection,
    hosts: DiscordHosts,
    token: String,
    waits: Waits,
    parent: Pid,
  )
}

/// What the link knows of its connections.
type Past {
  Past(session: Session, failures: Int)
}

/// Runs until the process that started it ends it.
pub fn start(
  database: pog.Connection,
  hosts: DiscordHosts,
  token: String,
  waits: Waits,
) -> actor.StartResult(Nil) {
  let link = Link(database:, hosts:, token:, waits:, parent: process.self())
  let pid =
    process.spawn(fn() {
      // A connection that ends or crashes is a message here.
      process.trap_exits(True)
      let exits =
        process.new_selector()
        |> process.select_trapped_exits(fn(exit) { exit })
      connect(link, exits, Past(mattermost_discord.new_session, 0))
    })
  Ok(actor.Started(pid, Nil))
}

fn connect(link: Link, exits: Selector(ExitMessage), past: Past) -> Nil {
  let told = process.new_subject()
  case dial(link, told, past.session) {
    Ok(connection) -> {
      let since = ffi.monotonic_ms()
      listen(link, exits, told, connection, past, False, since)
    }
    Error(NotOpened(reason:)) -> {
      wisp.log_warning("discord: no connection: " <> reason)
      pause(link, exits, failed(past))
    }
  }
}

/// After the third failure in a row the session is given up: Discord may refuse
/// to resume it, or its address may not answer.
fn failed(past: Past) -> Past {
  let session = case past.failures >= 2 {
    True -> mattermost_discord.new_session
    False -> past.session
  }
  Past(session, past.failures + 1)
}

type Event {
  Exited(ExitMessage)
  Said(Told)
}

/// Waits for the connection to end.
fn listen(
  link: Link,
  exits: Selector(ExitMessage),
  told: Subject(Told),
  connection: Pid,
  past: Past,
  live: Bool,
  since: Int,
) -> Nil {
  let selector =
    process.map_selector(exits, Exited)
    |> process.select_map(told, Said)
  case process.selector_receive_forever(selector) {
    Said(Kept(session)) -> {
      let past = Past(..past, session:)
      listen(link, exits, told, connection, past, live, since)
    }
    Said(Live) -> listen(link, exits, told, connection, past, True, since)
    Exited(exit) if exit.pid == link.parent -> process.kill(connection)
    Exited(exit) if exit.pid == connection -> {
      let stable = live && ffi.monotonic_ms() - since >= link.waits.stable_ms
      let past = case live, stable {
        _, True -> Past(..past, failures: 0)
        True, False -> Past(..past, failures: past.failures + 1)
        False, False -> failed(past)
      }
      pause(link, exits, past)
    }
    // A connection that was not made.
    Exited(_) -> listen(link, exits, told, connection, past, live, since)
  }
}

/// Waits, unless the hub ends this meanwhile, and connects again.
fn pause(link: Link, exits: Selector(ExitMessage), past: Past) -> Nil {
  let doubled =
    int.bitwise_shift_left(link.waits.again_ms, int.min(past.failures, 20))
  case
    process.selector_receive(exits, int.min(doubled, link.waits.longest_ms))
  {
    Ok(exit) if exit.pid == link.parent -> Nil
    Ok(_) -> pause(link, exits, past)
    Error(Nil) -> connect(link, exits, past)
  }
}

/// A timer of a connection.
type Tick {
  Beat
  NoHello
}

type Connection {
  Connection(
    session: Session,
    tick: Subject(Tick),
    /// 0 until Discord has said how often to beat.
    every_ms: Int,
    /// Discord has the last beat.
    beaten: Bool,
  )
}

/// Why there is no websocket, in words for the log.
type NotOpened {
  NotOpened(reason: String)
}

fn dial(
  link: Link,
  told: Subject(Told),
  session: Session,
) -> Result(Pid, NotOpened) {
  use address <- result.try(
    mattermost_discord.address(link.hosts, link.token, session)
    |> result.map_error(fn(failure) {
      NotOpened(mattermost.api_failure_to_string(failure))
    }),
  )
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
  let path = case string.ends_with(request.path, "/") {
    True -> request.path
    False -> request.path <> "/"
  }
  let request =
    request.Request(..request, path:)
    |> request.set_query([#("v", "10"), #("encoding", "json")])
    |> request.set_header("user-agent", mattermost_discord.user_agent)
  stratus.new_with_initialiser(request:, init: fn() {
    let tick = process.new_subject()
    let _ = process.send_after(tick, link.waits.hello_ms, NoHello)
    stratus.initialised(Connection(session, tick, 0, True))
    |> stratus.selecting(process.new_selector() |> process.select(tick))
    |> Ok
  })
  |> stratus.on_message(fn(state, message, connection) {
    case message {
      stratus.Text(frame) -> hear(link, told, connection, state, frame)
      stratus.User(Beat) -> beat(connection, state)
      stratus.User(NoHello) if state.every_ms == 0 -> stratus.stop()
      stratus.User(NoHello) | stratus.Binary(_) -> stratus.continue(state)
    }
  })
  |> stratus.on_close(fn(_, reason) {
    case reason {
      stratus.Custom(custom) ->
        wisp.log_warning(
          "discord: closed with code "
          <> int.to_string(stratus.get_custom_code(custom)),
        )
      _ -> Nil
    }
  })
  |> stratus.start
  |> result.map(fn(started) { started.pid })
  |> result.replace_error(NotOpened("the websocket was not opened"))
}

/// A connection whose last beat got no answer is broken without saying so.
fn beat(
  connection: stratus.Connection,
  state: Connection,
) -> stratus.Next(Connection, Tick) {
  case state.beaten {
    False -> {
      wisp.log_warning("discord: a beat got no answer")
      stratus.stop()
    }
    True -> {
      send(connection, mattermost_discord.beat(state.session))
      let _ = process.send_after(state.tick, state.every_ms, Beat)
      stratus.continue(Connection(..state, beaten: False))
    }
  }
}

fn hear(
  link: Link,
  told: Subject(Told),
  connection: stratus.Connection,
  state: Connection,
  frame: String,
) -> stratus.Next(Connection, Tick) {
  case
    mattermost_discord.hear(
      link.database,
      link.hosts,
      link.token,
      state.session,
      frame,
    )
  {
    Ok(heard) -> {
      let state = Connection(..state, session: heard.session)
      process.send(told, Kept(heard.session))
      option.map(heard.reply, send(connection, _))
      let state = case heard.beat_every_ms {
        Some(every_ms) if state.every_ms == 0 -> {
          // The first beat comes after a part of the time, as Discord asks.
          let first = int.random(int.max(every_ms, 1))
          let _ = process.send_after(state.tick, first, Beat)
          Connection(..state, every_ms:)
        }
        _ -> state
      }
      let state = case heard.beaten {
        True -> Connection(..state, beaten: True)
        False -> state
      }
      case heard.live {
        True -> process.send(told, Live)
        False -> Nil
      }
      case heard.is_new {
        True -> catch_up(link)
        False -> Nil
      }
      case heard.closing {
        True -> stratus.stop()
        False -> stratus.continue(state)
      }
    }
    Error(reason) -> {
      // What was not kept comes again when the session is resumed.
      wisp.log_warning(
        "discord: a frame was not taken: " <> string.inspect(reason),
      )
      stratus.stop()
    }
  }
}

fn send(connection: stratus.Connection, frame: String) -> Nil {
  case stratus.send_text_message(connection, frame) {
    Ok(Nil) -> Nil
    Error(reason) ->
      wisp.log_warning("discord: not sent: " <> string.inspect(reason))
  }
}

/// Reads apart from the connection, which has to go on beating.
fn catch_up(link: Link) -> Nil {
  let _ =
    process.spawn_unlinked(fn() {
      case mattermost_discord.catch_up(link.database, link.hosts, link.token) {
        Ok([]) -> Nil
        Ok(failed) ->
          wisp.log_warning(
            "discord: channels not read again: "
            <> int.to_string(list.length(failed)),
          )
        Error(failure) ->
          wisp.log_warning(
            "discord: nothing read again: " <> string.inspect(failure),
          )
      }
    })
  Nil
}
