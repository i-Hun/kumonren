//// One dedicated session for all turn hints. Losing the session costs no
//// state: the ordinary readers still poll and are woken again on reconnect.

import ffi
import gleam/erlang/process.{type ExitMessage, type Pid, type Selector}
import gleam/erlang/reference.{type Reference}
import gleam/int
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import jobs
import storage
import wisp

const first_pause_ms = 250

const longest_pause_ms = 5000

pub fn supervised(
  url: String,
  work: fn() -> Nil,
  stop: fn() -> Nil,
  journal: fn() -> Nil,
) -> supervision.ChildSpecification(Nil) {
  let database = jobs.queue_database(url)
  supervision.worker(fn() {
    case database {
      Error(storage.InvalidDatabaseUrl) ->
        Error(actor.InitFailed("the URL of the database is not valid"))
      Ok(database) -> {
        let open = fn() {
          use pid <- result.map(ffi.start_notifications(
            database,
            "kumonren_turn_signals",
          ))
          Connection(pid, ffi.listen(pid, _), ffi.notifications())
        }
        start(open, work, stop, journal)
      }
    }
  })
}

/// The session is linked to the caller and ends on disconnect. Postgrex's
/// automatic reconnect would give us no point at which to read what we missed.
pub type Connection {
  Connection(
    pid: Pid,
    listen: fn(String) -> Result(Reference, ffi.NotificationFailure),
    notifications: Selector(ffi.Notification),
  )
}

type Listener {
  Listener(
    parent: Pid,
    exits: Selector(ExitMessage),
    open: fn() -> Result(Connection, ffi.NotificationFailure),
    channels: List(#(String, fn() -> Nil)),
  )
}

type Message {
  Exited(ExitMessage)
  Hint(ffi.Notification)
}

/// The hub starts without waiting for the network.
pub fn start(
  open: fn() -> Result(Connection, ffi.NotificationFailure),
  work: fn() -> Nil,
  stop: fn() -> Nil,
  journal: fn() -> Nil,
) -> actor.StartResult(Nil) {
  let parent = process.self()
  let pid =
    process.spawn(fn() {
      process.trap_exits(True)
      let exits =
        process.new_selector()
        |> process.select_trapped_exits(fn(exit) { exit })
      let channels = [
        #("kumonren_work", work),
        #("kumonren_stop", stop),
        #("kumonren_journal", journal),
      ]
      connect(Listener(parent:, exits:, open:, channels:), first_pause_ms)
    })
  Ok(actor.Started(pid, Nil))
}

type Subscription {
  Subscription(channel: String, ref: Reference, wake: fn() -> Nil)
}

fn connect(listener: Listener, pause_ms: Int) -> Nil {
  case listener.open() {
    Error(_) -> retry(listener, pause_ms)
    Ok(connection) -> {
      let subscribed = {
        use #(channel, wake) <- list.try_map(listener.channels)
        use ref <- result.map(connection.listen(channel))
        Subscription(channel:, ref:, wake:)
      }
      case subscribed {
        Error(_) -> {
          process.kill(connection.pid)
          retry(listener, pause_ms)
        }
        Ok(subscriptions) -> {
          // Read after the last LISTEN: changes before it are visible now,
          // and hints arriving during the reads already have a mailbox.
          list.each(subscriptions, fn(subscription) { subscription.wake() })
          let messages =
            process.map_selector(listener.exits, Exited)
            |> process.merge_selector(process.map_selector(
              connection.notifications,
              Hint,
            ))
          hold(listener, connection.pid, messages, subscriptions)
        }
      }
    }
  }
}

fn hold(
  listener: Listener,
  pid: Pid,
  messages: Selector(Message),
  subscriptions: List(Subscription),
) -> Nil {
  case process.selector_receive_forever(messages) {
    Exited(exit) if exit.pid == listener.parent -> process.kill(pid)
    Exited(exit) if exit.pid == pid -> retry(listener, first_pause_ms)
    Exited(_) -> hold(listener, pid, messages, subscriptions)
    Hint(hint) -> {
      case hint.pid == pid && hint.payload == <<>> {
        True -> dispatch(hint, subscriptions)
        False -> Nil
      }
      hold(listener, pid, messages, subscriptions)
    }
  }
}

fn dispatch(hint: ffi.Notification, subscriptions: List(Subscription)) -> Nil {
  case subscriptions {
    [] -> Nil
    [subscription, ..]
      if hint.ref == subscription.ref && hint.channel == subscription.channel
    -> subscription.wake()
    [_, ..rest] -> dispatch(hint, rest)
  }
}

fn retry(listener: Listener, pause_ms: Int) -> Nil {
  case pause_ms == first_pause_ms {
    True -> wisp.log_warning("turn notifications unavailable; retrying")
    False -> Nil
  }
  pause(listener, pause_ms, ffi.monotonic_ms() + pause_ms)
}

fn pause(listener: Listener, pause_ms: Int, until: Int) -> Nil {
  let left = int.max(0, until - ffi.monotonic_ms())
  case process.selector_receive(listener.exits, left) {
    Ok(exit) if exit.pid == listener.parent -> Nil
    // An exit from a failed connection attempt.
    Ok(_) -> pause(listener, pause_ms, until)
    Error(Nil) -> connect(listener, int.min(longest_pause_ms, pause_ms * 2))
  }
}
