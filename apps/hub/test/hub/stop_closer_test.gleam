//// The hub ends the turns of engines that were asked to stop and are silent.

import envoy
import gleam/erlang/process
import gleam/list
import gleam/option.{None}
import hub/context.{type Context, Context}
import hub/stop_closer
import hub/support
import pog
import sessions
import storage

/// Turns that must stop and whose engine lost its lease.
fn silent(context: Context, count: Int) -> List(String) {
  support.drain(context)
  let short = Context(..context, claim_seconds: 1)
  let asked =
    list.repeat(Nil, count)
    |> list.map(fn(_) {
      let session = support.fresh("s")
      let turn = support.claimed(short, session)
      assert sessions.stop_turn(
          context.turns,
          session_id: session,
          turn_id: turn.id,
        )
        == Ok(sessions.StopAsked)
      session
    })
  process.sleep(1100)
  asked
}

fn all_are(
  context: Context,
  asked: List(String),
  state: sessions.State,
) -> Bool {
  list.all(asked, fn(session) { support.states(context, session) == [state] })
}

pub fn one_pass_closes_every_silent_turn_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let assert Ok(_) = stop_closer.pass(context)
  let asked = silent(context, 3)
  assert all_are(context, asked, sessions.Stopping)
  // The lease of a turn that another test left may have run out meanwhile.
  let assert Ok(closed) = stop_closer.pass(context)
  assert closed >= 3
  assert all_are(context, asked, sessions.Stopped)
  assert stop_closer.pass(context) == Ok(0)
}

pub fn a_pass_without_a_database_is_a_refusal_test() -> Nil {
  let assert Ok(pool) =
    storage.pool(
      process.new_name("closed_port"),
      "postgres://nobody:none@127.0.0.1:1/none",
      1,
    )
  let assert Ok(started) = pog.start(pool)
  assert stop_closer.pass(context.build(
      started.data,
      support.configuration(),
      None,
    ))
    == Error(sessions.TryAgain)
  // A pool that keeps retrying stalls the driver for the tests after this one.
  process.send_exit(started.pid)
}

/// Without a pool even the call of the database crashes. The closer goes on and
/// closes the turn when the database is back.
pub fn the_closer_outlives_the_database_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let asked = silent(context, 1)
  let name = process.new_name("late_pool")
  let hub =
    context.build(pog.named_connection(name), support.configuration(), None)
  let assert Ok(closer) = stop_closer.start(hub, period_ms: 100)
  process.sleep(250)
  assert process.is_alive(closer.pid)
  assert all_are(context, asked, sessions.Stopping)

  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(pool) = storage.pool(name, url, 1)
  let assert Ok(started) = pog.start(pool)
  assert closed_within(context, asked, 100)
  process.unlink(closer.pid)
  process.kill(closer.pid)
  process.send_exit(started.pid)
}

fn closed_within(context: Context, asked: List(String), tries: Int) -> Bool {
  case all_are(context, asked, sessions.Stopped), tries {
    True, _ -> True
    False, 0 -> False
    False, _ -> {
      process.sleep(50)
      closed_within(context, asked, tries - 1)
    }
  }
}
