//// Managed schedules through the public trigger API on a migrated PostgreSQL.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import triggers
import triggers/sql

const first = 1_767_225_600

fn with_pool(run: fn(pog.Connection, String) -> Nil) -> Nil {
  let assert Ok(address) = envoy.get("DATABASE_URL")
  let assert Ok(config) =
    storage.pool(process.new_name("test_pool"), address, 4)
  let assert Ok(started) = pog.start(config)
  let person = "distribution-" <> int.to_string(int.random(1_000_000_000))
  run(started.data, person)
  process.send_exit(started.pid)
}

fn with_db(run: fn(pog.Connection, String) -> Nil) -> Nil {
  use database, person <- with_pool
  let assert Error(Nil) = {
    use tx <- storage.transaction(database, fn(_) { Nil })
    run(tx, person)
    Error(Nil)
  }
  Nil
}

fn ordinary(database: pog.Connection, person: String) -> String {
  let draft =
    triggers.draft(
      None,
      "Orders",
      "Private prompt",
      None,
      triggers.cron("@daily", "UTC"),
      None,
      triggers.kept,
    )
  let assert Ok(id) = triggers.create(database, person, draft, now: first)
  id
}

fn check(
  database: pog.Connection,
  person: String,
  expression: String,
  zone: String,
  previous: Option(String),
) -> Result(Nil, triggers.DistributionRefusal) {
  triggers.check_distribution_cron(
    database,
    person,
    " Orders ",
    "New prompt",
    expression,
    zone,
    previous,
    first,
  )
}

fn stage(
  database: pog.Connection,
  person: String,
  prompt: String,
  expression: String,
  previous: Option(String),
  now: Int,
) -> Result(String, triggers.DistributionRefusal) {
  triggers.stage_distribution_cron(
    database,
    person,
    " Orders ",
    prompt,
    expression,
    "UTC",
    previous,
    now,
  )
}

fn due(tx: pog.Connection, id: String, now: Int) -> triggers.Waiting {
  let assert Ok(_) = triggers.fire(tx, now:)
  let assert Ok(waiting) = triggers.waiting(tx)
  let assert Ok(run) = list.find(waiting, fn(run) { run.trigger_id == id })
  run
}

fn resume_shown(
  database: pog.Connection,
  person: String,
  id: String,
  now: Int,
) -> Result(Nil, triggers.NotResumed) {
  let assert Ok(found) = triggers.of_person(database, person)
  let assert Ok(schedule) = list.find(found, fn(schedule) { schedule.id == id })
  let assert Some(_) = schedule.definition_version
  triggers.resume_definition(
    database,
    person,
    id,
    schedule.definition_version,
    now,
  )
}

pub fn a_staged_cron_only_runs_after_explicit_resume_test() -> Nil {
  use tx, person <- with_db
  let assert Ok(id) = stage(tx, person, "Find orders", "* * * * *", None, first)
  let assert Ok([schedule]) = triggers.of_person(tx, person)
  assert schedule.paused
  assert schedule.name == "Orders"
  assert schedule.team == None
  assert schedule.conversation == None
  assert schedule.script == None
  assert schedule.report == triggers.kept
  assert triggers.expression(schedule.plan) == Some(#("* * * * *", "UTC"))
  let assert Ok(_) = triggers.fire(tx, now: first + 60)
  assert triggers.history(tx, person, id) == Ok([])

  let assert Ok(Nil) = resume_shown(tx, person, id, first + 60)
  let run = due(tx, id, first + 120)
  assert run.planned_at == first + 120
  assert run.prompt == "Find orders"
  assert run.event == None
}

pub fn an_update_keeps_completed_history_and_discards_waiting_runs_test() -> Nil {
  use tx, person <- with_db
  let assert Ok(id) = stage(tx, person, "Old prompt", "* * * * *", None, first)
  let assert Ok(Nil) = resume_shown(tx, person, id, first)
  let sent = due(tx, id, first + 60)
  let assert Ok(Nil) = triggers.end(tx, sent, triggers.Sent("orders"), None)
  let pending = due(tx, id, first + 120)

  assert stage(tx, person, "New prompt", "30 * * * *", Some(id), first + 120)
    == Ok(id)
  let assert Ok([schedule]) = triggers.of_person(tx, person)
  assert schedule.paused
  assert schedule.prompt == "New prompt"
  assert triggers.expression(schedule.plan) == Some(#("30 * * * *", "UTC"))
  assert triggers.still_due(tx, id, pending.slot) == Ok(False)
  let assert Ok([stopped, completed]) = triggers.history(tx, person, id)
  assert stopped.outcome == Some(triggers.Refused("stopped"))
  assert completed.outcome == Some(triggers.Sent("orders"))
}

pub fn a_preview_is_read_only_and_uses_cron_validation_test() -> Nil {
  use database, person <- with_pool
  let assert Ok(Ok(Nil)) = {
    use tx <- storage.snapshot(database)
    check(tx, person, "@daily", "UTC", None)
  }
  let assert Ok(Error(_)) = {
    use tx <- storage.snapshot(database)
    check(tx, person, "@daily", "not-a-zone", None)
  }
  let assert Ok(Error(_)) = {
    use tx <- storage.snapshot(database)
    check(tx, person, "every morning", "UTC", None)
  }
  assert triggers.of_person(database, person) == Ok([])
}

pub fn an_unmanaged_same_name_cannot_be_installed_over_test() -> Nil {
  use tx, person <- with_db
  let id = ordinary(tx, person)
  let assert Error(reason) = check(tx, person, "@daily", "UTC", None)
  assert stage(tx, person, "New prompt", "@daily", None, first) == Error(reason)
  let assert Ok([schedule]) = triggers.of_person(tx, person)
  assert schedule.id == id
  assert schedule.prompt == "Private prompt"
  assert !schedule.paused
}

pub fn a_duplicate_created_after_install_cannot_redirect_an_update_test() -> Nil {
  use tx, person <- with_db
  let assert Ok(managed) =
    stage(tx, person, "Old prompt", "* * * * *", None, first)
  let other = ordinary(tx, person)
  let assert Error(reason) = check(tx, person, "@daily", "UTC", Some(managed))
  assert stage(tx, person, "New prompt", "@daily", Some(managed), first)
    == Error(reason)
  let assert Ok(True) = triggers.remove(tx, person, managed)
  assert result.is_error(stage(
    tx,
    person,
    "New prompt",
    "@daily",
    Some(managed),
    first,
  ))
  let assert Ok([schedule]) = triggers.of_person(tx, person)
  assert schedule.id == other
  assert schedule.prompt == "Private prompt"
}

pub fn a_deleted_schedule_cannot_be_replaced_on_update_test() -> Nil {
  use tx, person <- with_db
  let assert Ok(id) = stage(tx, person, "Old prompt", "@daily", None, first)
  let assert Ok(True) = triggers.remove(tx, person, id)
  let assert Error(reason) = check(tx, person, "@daily", "UTC", Some(id))
  assert stage(tx, person, "New prompt", "@daily", Some(id), first)
    == Error(reason)
  assert triggers.of_person(tx, person) == Ok([])
}

pub fn an_outer_transaction_can_discard_a_staged_schedule_test() -> Nil {
  use database, person <- with_pool
  let assert Error(Nil) = {
    use tx <- storage.transaction(database, fn(_) { Nil })
    let assert Ok(_) = stage(tx, person, "New prompt", "@daily", None, first)
    Error(Nil)
  }
  assert triggers.of_person(database, person) == Ok([])
}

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
        Ok(reply) -> Some(reply)
        Error(Nil) -> await_lock(tx, done, attempts - 1)
      }
  }
}

pub fn an_ordinary_create_already_in_flight_cannot_be_adopted_test() -> Nil {
  use database, person <- with_pool
  let done = process.new_subject()
  let assert Ok(#(id, early)) = {
    use tx <- storage.transaction(database, fn(error) { error })
    let id = ordinary(tx, person)
    process.spawn(fn() {
      process.send(
        done,
        stage(database, person, "New prompt", "@daily", None, first),
      )
    })
    Ok(#(id, await_lock(tx, done, 200)))
  }
  let actual = case early {
    Some(reply) -> reply
    None -> {
      let assert Ok(reply) = process.receive(done, within: 3000)
      reply
    }
  }
  let assert Error(expected) = check(database, person, "@daily", "UTC", None)
  let assert Ok(found) = triggers.of_person(database, person)
  list.each(found, fn(schedule) {
    let assert Ok(True) = triggers.remove(database, person, schedule.id)
  })
  assert early == None
  assert actual == Error(expected)
  let assert [schedule] = found
  assert schedule.id == id
  assert schedule.prompt == "Private prompt"
}

pub fn an_unattested_resume_waiting_on_an_update_cannot_start_the_new_cron_test() -> Nil {
  use database, person <- with_pool
  let assert Ok(id) =
    stage(database, person, "Old prompt", "* * * * *", None, first)
  let done = process.new_subject()
  let assert Ok(early) = {
    use tx <- storage.transaction(database, fn(error) { error })
    let assert Ok(_) =
      stage(tx, person, "New prompt", "30 * * * *", Some(id), first)
    process.spawn(fn() {
      process.send(done, triggers.resume(database, person, id, now: first))
    })
    Ok(await_lock(tx, done, 200))
  }
  let assert None = early
  let assert Ok(replied) = process.receive(done, within: 3000)
  let assert Ok([schedule]) = triggers.of_person(database, person)
  let assert Ok(True) = triggers.remove(database, person, id)
  assert replied == Error(triggers.DefinitionChanged)
  assert schedule.paused
  assert schedule.next_at == Some(first + 1800)
}

pub fn a_waiting_run_is_not_admitted_after_a_concurrent_update_test() -> Nil {
  use database, person <- with_pool
  let assert Ok(id) =
    stage(database, person, "Old prompt", "* * * * *", None, first)
  let assert Ok(Nil) = resume_shown(database, person, id, first)
  let run = due(database, id, first + 60)
  let done = process.new_subject()
  let assert Ok(early) = {
    use tx <- storage.transaction(database, fn(error) { error })
    let assert Ok(_) =
      stage(tx, person, "New prompt", "30 * * * *", Some(id), first + 60)
    process.spawn(fn() {
      process.send(done, triggers.still_due(database, id, run.slot))
    })
    Ok(await_lock(tx, done, 200))
  }
  let assert Ok(True) = triggers.remove(database, person, id)
  assert early == None
  assert process.receive(done, within: 3000) == Ok(Ok(False))
}

pub fn a_late_refusal_does_not_pause_a_revised_and_resumed_schedule_test() -> Nil {
  use tx, person <- with_db
  let assert Ok(id) = stage(tx, person, "Old prompt", "* * * * *", None, first)
  let assert Ok(Nil) = resume_shown(tx, person, id, first)
  let stale = due(tx, id, first + 60)
  let assert Ok(_) =
    stage(tx, person, "New prompt", "30 * * * *", Some(id), first + 60)
  let assert Ok(Nil) = resume_shown(tx, person, id, first + 60)

  let assert Ok(Nil) =
    triggers.pause_after_refusal(tx, person, id, stale.slot, "person_disabled")
  let assert Ok([schedule]) = triggers.of_person(tx, person)
  assert !schedule.paused
}

pub fn a_current_refusal_pauses_the_schedule_with_its_own_reason_test() -> Nil {
  use tx, person <- with_db
  let assert Ok(id) = stage(tx, person, "Find orders", "* * * * *", None, first)
  let assert Ok(Nil) = resume_shown(tx, person, id, first)
  let current = due(tx, id, first + 60)
  let assert Ok(_) = triggers.fire(tx, now: first + 120)

  let assert Ok(Nil) =
    triggers.pause_after_refusal(
      tx,
      person,
      id,
      current.slot,
      "person_disabled",
    )
  let assert Ok([schedule]) = triggers.of_person(tx, person)
  assert schedule.paused
  let assert Ok([stopped, cause]) = triggers.history(tx, person, id)
  assert stopped.outcome == Some(triggers.Refused("stopped"))
  assert cause.outcome == Some(triggers.Refused("person_disabled"))
}
