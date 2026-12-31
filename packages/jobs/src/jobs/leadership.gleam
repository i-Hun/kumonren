//// One election per VM. A contender may serve requests, but it starts no
//// background work before it wins. A reconnect must not let old processes run
//// under a fresh epoch.

import ffi
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/io
import gleam/result
import jobs/leadership/sql
import pog
import storage

type Event {
  Won(epoch: Int)
  Alive
  Lost
}

pub type Failure {
  NotLeader
}

/// This pool is private. One checkout, never returned while serving, never
/// shared with the request or notification pools. A failed checkout, a lost
/// socket or a different backend ends this tenure rather than re-electing it.
pub fn lead(url: String) -> Result(Nil, Failure) {
  let name = process.new_name("direct_leadership")
  use config <- result.try(
    storage.pool(name, url, 1) |> result.replace_error(NotLeader),
  )
  use pool <- result.try(pog.start(config) |> result.replace_error(NotLeader))
  let ready = process.new_subject()
  let watcher = process.spawn(fn() { watch(pool.data, ready) })
  let monitor = process.monitor(watcher)
  let event =
    process.new_selector()
    |> process.select(ready)
    |> process.select_specific_monitor(monitor, fn(_) { Lost })
    |> process.selector_receive_forever
  case event {
    Won(epoch) -> {
      storage.install_writer("kumonren:" <> int.to_string(epoch), check_writer(
        _,
        epoch,
      ))
      Ok(Nil)
    }
    Lost | Alive -> Error(NotLeader)
  }
}

fn watch(database: pog.Connection, ready: Subject(Event)) -> Nil {
  let events = process.new_subject()
  let owner =
    process.spawn_unlinked(fn() { ffi.held(database, contend(_, events)) })
  let selector =
    process.new_selector()
    |> process.select(events)
    |> process.select_specific_monitor(process.monitor(owner), fn(_) { Lost })
  case process.selector_receive_forever(selector) {
    Won(epoch) -> {
      process.send(ready, Won(epoch))
      supervise(selector)
    }
    Lost | Alive -> process.send(ready, Lost)
  }
}

// A slow database is not a lost one: every write is fenced by its epoch, so a
// hub may wait out a stall. A broken connection ends the tenure at once.
const silence_ms = 10_000

// A checked-out socket can block even when the other side has vanished.
// Do not rely on TCP keepalive, pool restarts or the HTTP server noticing.
fn supervise(events: process.Selector(Event)) -> Nil {
  case process.selector_receive(events, within: silence_ms) {
    Ok(Alive) -> supervise(events)
    Ok(Lost) | Ok(Won(_)) | Error(Nil) -> {
      io.println_error("hub lost leadership: stale_epoch")
      ffi.halt(1)
    }
  }
}

// PostgreSQL frees the lock of a hub whose machine vanished only when it drops
// that session. By default it takes about two hours to notice.
fn contend(session: pog.Connection, events: Subject(Event)) -> Nil {
  case sql.keep_alive(session) {
    Ok(_) -> campaign(session, events)
    Error(_) -> Nil
  }
}

fn campaign(session: pog.Connection, events: Subject(Event)) -> Nil {
  case sql.campaign(session) {
    Ok(pog.Returned(rows: [row], ..)) if row.epoch == 0 -> {
      process.sleep(500)
      campaign(session, events)
    }
    Ok(pog.Returned(rows: [row], ..)) if row.epoch > 0 ->
      heartbeat(session, events, row.epoch, Won(row.epoch))
    Ok(_) | Error(_) -> Nil
  }
}

fn heartbeat(
  session: pog.Connection,
  events: Subject(Event),
  epoch: Int,
  event: Event,
) -> Nil {
  case sql.fence(session, epoch) {
    Ok(pog.Returned(rows: [sql.FenceRow(holder: True)], ..)) -> {
      process.send(events, event)
      process.sleep(250)
      heartbeat(session, events, epoch, Alive)
    }
    Ok(_) | Error(_) -> Nil
  }
}

/// A stream may follow a new leader between transactions, never within one.
/// jobs.fence checks the live lock and holds the epoch row until commit.
pub fn check_stream_writer(
  transaction: pog.Connection,
) -> Result(Nil, pog.QueryError) {
  use returned <- result.try(sql.fence_stream(transaction))
  case returned.rows {
    [row] if row.backend > 0 -> Ok(Nil)
    _ -> Error(pog.ConnectionUnavailable)
  }
}

/// The database raises stale_epoch before the transaction can do any work.
pub fn check_writer(
  transaction: pog.Connection,
  epoch: Int,
) -> Result(Nil, pog.QueryError) {
  use returned <- result.try(sql.fence(transaction, epoch))
  case returned.rows {
    [_] -> Ok(Nil)
    _ -> Error(pog.ConnectionUnavailable)
  }
}
