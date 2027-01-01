//// What goes with a schedule that was removed or has nothing left to start.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import manual_schedules
import pog
import storage
import trigger_loops
import triggers
import triggers/sql

/// 2026-01-01 00:00:00 UTC.
const new_year = 1_767_225_600

fn with_db(run: fn(pog.Connection, String) -> Nil) -> Nil {
  let assert Ok(address) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("test_pool"), address, 4)
  let assert Ok(started) = pog.start(config)
  let person = "p" <> int.to_string(int.random(1_000_000_000))
  run(started.data, person)
  let assert Ok(all) = triggers.of_person(started.data, person)
  list.each(all, fn(one) { triggers.remove(started.data, person, one.id) })
  process.send_exit(started.pid)
}

fn make(
  database: pog.Connection,
  person: String,
  plan: triggers.Plan,
  script: Option(String),
) -> String {
  let draft =
    triggers.draft(None, "Report", "Read it", None, plan, script, triggers.kept)
  let assert Ok(id) = triggers.create(database, person, draft, now: new_year)
  id
}

/// The run of a trigger that is due, sent to a conversation.
fn sent(database: pog.Connection, id: String, now: Int) -> triggers.Waiting {
  let assert Ok(_) = triggers.fire(database, now:)
  let assert Ok(waiting) = triggers.waiting(database)
  let assert Ok(run) = list.find(waiting, fn(run) { run.trigger_id == id })
  let assert Ok(Nil) =
    triggers.bind(database, id, run.slot, "s-" <> id, "the message")
  let assert Ok(Nil) = triggers.end(database, run, triggers.Sent("c1"), None)
  run
}

fn kept(database: pog.Connection, id: String) -> sql.KeptTextsRow {
  let assert Ok(pog.Returned(rows: [row], ..)) = sql.kept_texts(database, id)
  row
}

fn ids(database: pog.Connection, person: String) -> List(String) {
  let assert Ok(all) = triggers.of_person(database, person)
  list.map(all, fn(one) { one.id })
}

pub fn a_removed_schedule_keeps_its_name_and_no_prompt_test() -> Nil {
  use database, person <- with_db
  let id = make(database, person, triggers.cron("@daily", "UTC"), None)
  assert triggers.remove(database, person, id) == Ok(True)
  assert kept(database, id) == sql.KeptTextsRow("Report", "", "", "", True)
  // A repeat still finds it.
  assert triggers.remove(database, person, id) == Ok(True)
}

pub fn a_removed_loop_keeps_no_stop_condition_test() -> Nil {
  use database, person <- with_db
  let id = "loop-" <> person
  let settings = trigger_loops.Settings(3, 1000, 5, 5, Some("It is delivered"))
  let assert Ok(True) =
    trigger_loops.create(
      database,
      id:,
      person_id: person,
      name: "Delivery",
      prompt: "Check it",
      conversation: "c1",
      session_id: "s-" <> id,
      settings:,
      now: new_year,
    )
  assert triggers.remove(database, person, id) == Ok(True)
  assert kept(database, id) == sql.KeptTextsRow("Delivery", "", "", "", True)
}

/// The engine may read the script after the removal: the turn is there already.
pub fn a_script_goes_with_the_last_run_of_a_removed_schedule_test() -> Nil {
  use database, person <- with_db
  let plan = triggers.cron("@hourly", "UTC")
  let id = make(database, person, plan, Some("./check"))
  let run = sent(database, id, new_year + 3600)
  assert triggers.remove(database, person, id) == Ok(True)
  let assert Ok(_) = triggers.drop_old(database, 3600)
  assert triggers.scripts(database, "s-" <> id)
    == Ok([#(#(triggers.message_key(id, run.slot), "the message"), "./check")])
  let assert Ok(_) = triggers.drop_old(database, 0)
  assert kept(database, id) == sql.KeptTextsRow("Report", "", "", "", True)
}

pub fn a_finished_schedule_leaves_the_list_with_its_last_run_test() -> Nil {
  use database, person <- with_db
  let at = new_year + 60
  let id = make(database, person, triggers.once(at), Some("./check"))
  let _ = sent(database, id, at)
  let later = make(database, person, triggers.once(at + 60), None)
  let daily = make(database, person, triggers.cron("@daily", "UTC"), None)
  let event =
    make(database, person, triggers.event(triggers.standard, None), None)
  let assert Ok(_) = triggers.drop_old(database, 3600)
  assert list.length(ids(database, person)) == 4
  let assert Ok(_) = triggers.drop_old(database, 0)
  let left = ids(database, person)
  assert list.length(left) == 3
  assert list.all([later, daily, event], list.contains(left, _))
  assert kept(database, id) == sql.KeptTextsRow("Report", "", "", "", True)
  // Nothing is left to do for it.
  assert triggers.drop_old(database, 0) == Ok(0)
}

pub fn a_finished_schedule_stays_while_a_run_of_it_waits_test() -> Nil {
  use database, person <- with_db
  let at = new_year + 60
  let id = make(database, person, triggers.once(at), None)
  let _ = sent(database, id, at)
  let assert Ok(#(_, True)) =
    manual_schedules.enqueue(database, person, id, "again")
  let assert Ok(_) = triggers.drop_old(database, 0)
  assert ids(database, person) == [id]
  let assert Ok([run]) = triggers.history(database, person, id)
  assert run.outcome == None
}

pub fn an_active_loop_between_its_runs_stays_test() -> Nil {
  use database, person <- with_db
  let id = "loop-" <> person
  let settings = trigger_loops.Settings(3, 1000, 5, 5, None)
  let assert Ok(True) =
    trigger_loops.create(
      database,
      id:,
      person_id: person,
      name: "Delivery",
      prompt: "Check it",
      conversation: "c1",
      session_id: "s-" <> id,
      settings:,
      now: new_year,
    )
  let assert Ok(_) = triggers.fire(database, now: new_year + 5)
  let assert Ok(_) = triggers.drop_old(database, 0)
  assert ids(database, person) == [id]
  // It ends, and goes when its runs do.
  let assert Ok(runs) = triggers.waiting(database)
  let assert Ok(run) = list.find(runs, fn(run) { run.trigger_id == id })
  let assert Ok(Nil) =
    trigger_loops.refuse(database, id, run.slot, "conversation_gone")
  let assert Ok(_) = triggers.drop_old(database, 0)
  assert ids(database, person) == []
}
