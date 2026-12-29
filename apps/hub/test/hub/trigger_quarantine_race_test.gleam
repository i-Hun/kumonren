//// A trigger created after quarantine while the worker was down. Release
//// must serialize with both incoming events and a worker's late refusal.

import exception
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/agent_quarantine
import hub/agent_support
import hub/context.{Context}
import hub/delegation_support as split
import hub/sql
import hub/support
import hub/team_board_support.{type World} as board
import hub/trigger_loop
import people
import pog
import sessions
import storage
import trigger_events
import triggers

/// A minute boundary in UTC.
const first = 1_767_225_600

fn with_late_trigger(
  plan: triggers.Plan,
  run: fn(World, String, String, String) -> Nil,
) -> Nil {
  use world <- board.with_world
  let name = support.fresh("faulty")
  agent_support.publish(world.database, "company", name, 1, "", "Help.")
  let session = support.fresh("report")
  let #(turn, _) =
    agent_support.asked(world.context, session, "company/" <> name)
  split.finish(world.context, turn, "Ready")
  let assert Ok(_) =
    agent_quarantine.change(
      world.context,
      "company",
      name,
      world.admin,
      "wrong reports",
      0,
      True,
    )
  let draft =
    triggers.draft(
      None,
      "Report",
      "Find late orders",
      Some(session),
      plan,
      None,
      triggers.kept,
    )
  let assert Ok(id) =
    triggers.create(
      world.database,
      people.local_user.id,
      draft,
      now: first - 60,
    )
  use <- exception.defer(fn() {
    let assert Ok(True) =
      triggers.remove(world.database, people.local_user.id, id)
  })
  run(world, name, session, id)
  let assert Ok([_]) = sessions.read_session(world.context.turns, session)
  Nil
}

fn release(world: World, name: String, tx: pog.Connection) -> Nil {
  let assert Ok(_) =
    agent_quarantine.change(
      Context(..world.context, database: tx),
      "company",
      name,
      world.admin,
      "fixed reports",
      1,
      False,
    )
  Nil
}

/// The other connection either reached our lock or finished without waiting.
fn await_lock(
  tx: pog.Connection,
  done: process.Subject(a),
  attempts: Int,
) -> Option(a) {
  let assert True = attempts > 0
  let assert Ok(waiting) = sql.waiting_on_us(tx)
  case waiting.rows {
    [_, ..] -> None
    [] ->
      case process.receive(done, within: 10) {
        Ok(value) -> Some(value)
        Error(Nil) -> await_lock(tx, done, attempts - 1)
      }
  }
}

fn assert_paused(world: World, id: String) -> Nil {
  let assert Ok(found) =
    triggers.of_person(world.database, people.local_user.id)
  let assert Ok(trigger) = list.find(found, fn(trigger) { trigger.id == id })
  assert trigger.paused
}

pub fn a_webhook_during_release_cannot_leave_a_run_for_resume_test() -> Nil {
  let plan = triggers.event(triggers.token("x-token"), None)
  use world, name, _session, id <- with_late_trigger(plan)
  use other <- support.with_database
  let master = "a secret of the installation, long enough"
  let token = trigger_events.secret(master, id)
  let event =
    trigger_events.incoming(id, [#("x-token", token)], <<"order late":utf8>>)
  let done = process.new_subject()
  let assert Ok(early) = {
    use tx <- storage.transaction(other, fn(error) { error })
    // The sweep is complete, but another connection still sees an active hook.
    release(world, name, tx)
    process.spawn(fn() {
      process.send(
        done,
        trigger_events.receive(world.database, master, event, now: first),
      )
    })
    Ok(await_lock(tx, done, 200))
  }
  let received = case early {
    Some(value) -> value
    None -> {
      let assert Ok(value) = process.receive(done, within: 3000)
      value
    }
  }
  trigger_loop.pass(world.context, now: first)
  assert received == Error(trigger_events.TriggerPaused)
  assert_paused(world, id)
  let person = people.local_user.id
  assert triggers.history(world.database, person, id) == Ok([])
  let assert Ok(Nil) = triggers.resume(world.database, person, id, now: first)
  trigger_loop.pass(world.context, now: first)
}

pub fn a_late_refusal_does_not_lock_the_run_ahead_of_release_test() -> Nil {
  use world, name, _session, id <- with_late_trigger(triggers.cron(
    "* * * * *",
    "UTC",
  ))
  use other <- support.with_database
  let assert Ok(_) = triggers.fire(world.database, now: first)
  let done = process.new_subject()
  let assert Ok(can_release) = {
    use tx <- storage.transaction(other, fn(error) { error })
    // Firing the next minute holds the trigger but not the first run.
    let assert Ok(_) = triggers.fire(tx, now: first + 60)
    process.spawn(fn() {
      trigger_loop.pass(world.context, now: first)
      process.send(done, Nil)
    })
    let assert None = await_lock(tx, done, 200)
    // Waiting skips locked runs. If the worker holds the first run while
    // waiting for our trigger, sweeping it would now deadlock.
    let assert Ok(available) = triggers.waiting(tx)
    let can_release =
      list.any(available, fn(run) {
        run.trigger_id == id && run.planned_at == first
      })
    case can_release {
      True -> release(world, name, tx)
      False -> Nil
    }
    Ok(can_release)
  }
  assert process.receive(done, within: 3000) == Ok(Nil)
  assert can_release
  assert_paused(world, id)
  let assert Ok([later, earlier]) =
    triggers.history(world.database, people.local_user.id, id)
  let refused = Some(triggers.Refused("agent_quarantined"))
  assert earlier.outcome == refused
  assert later.outcome == refused
  trigger_loop.pass(world.context, now: first + 120)
}
