//// A distribution update and a due run meet at inbox admission.

import exception
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/company_people
import hub/context.{type Context, Context}
import hub/message_intake
import hub/sql
import hub/support
import hub/trigger_loop
import pog
import rights
import sessions
import storage
import triggers

const first = 1_767_225_600

fn stage(
  database: pog.Connection,
  person: String,
  name: String,
  previous: Option(String),
  prompt: String,
) -> Result(String, triggers.DistributionRefusal) {
  triggers.stage_distribution_cron(
    database,
    person,
    name,
    prompt,
    "* * * * *",
    "UTC",
    previous,
    first,
  )
}

fn with_run(check: fn(Context, triggers.Waiting, String) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let person = company_people.someone(database, "Scheduler").id
  let name = support.fresh("schedule")
  let assert Ok(id) = stage(database, person, name, None, "Original prompt")
  use <- exception.defer(fn() {
    let assert Ok(True) = triggers.remove(database, person, id)
  })
  let assert Ok([schedule]) = triggers.of_person(database, person)
  let assert Ok(Nil) =
    triggers.resume_definition(
      database,
      person,
      id,
      schedule.definition_version,
      first,
    )
  let assert Ok(_) = triggers.fire(database, now: first + 60)
  let assert Ok(waiting) = triggers.waiting(database)
  let assert Ok(run) = list.find(waiting, fn(run) { run.trigger_id == id })
  let conversation =
    "trigger-" <> string.slice(id, 0, 16) <> "-" <> int.to_string(run.slot)
  check(context, run, conversation)
}

fn update(database: pog.Connection, run: triggers.Waiting) -> Nil {
  let assert Ok(_) =
    stage(database, run.person_id, run.name, Some(run.trigger_id), "New prompt")
  Nil
}

/// Release the winning transaction only once the other has hit its SQL lock.
fn await_lock(tx: pog.Connection, attempts: Int) -> Nil {
  let assert True = attempts > 0
  let assert Ok(waiting) = sql.waiting_on_us(tx)
  case waiting.rows {
    [_, ..] -> Nil
    [] -> {
      process.sleep(10)
      await_lock(tx, attempts - 1)
    }
  }
}

pub fn admission_committing_first_keeps_the_run_in_history_test() -> Nil {
  use context, run, conversation <- with_run
  use other <- support.with_database
  let finished = process.new_subject()
  let run_key = triggers.message_key(run.trigger_id, run.slot)
  let accept = fn(session, key, text, sandbox, choice) {
    case key == run_key {
      False -> context.accept_with_choice(session, key, text, sandbox, choice)
      True -> {
        let assert Ok(receipt) = {
          use tx <- storage.transaction(other, message_intake.failed)
          let assert Ok(receipt) =
            message_intake.accept(
              tx,
              context.model,
              [context.model],
              session,
              key,
              text,
              sandbox,
              choice,
            )
          process.spawn(fn() {
            update(context.database, run)
            process.send(finished, Nil)
          })
          await_lock(tx, 200)
          Ok(receipt)
        }
        // The update gets to finish before the intake response reaches its caller.
        assert process.receive(finished, within: 3000) == Ok(Nil)
        Ok(receipt)
      }
    }
  }
  trigger_loop.pass(
    Context(..context, accept_with_choice: accept),
    now: first + 60,
  )
  let assert Ok([past]) =
    triggers.history(context.database, run.person_id, run.trigger_id)
  assert past.outcome == Some(triggers.Sent(conversation))
  trigger_loop.pass(context, now: first + 120)
  let assert Ok(session) =
    trigger_loop.heard_in(context, run.person_id, None, conversation)
  let assert Ok([entry]) = sessions.read_session(context.turns, session)
  assert string.starts_with(entry.text, "Original prompt")
}

pub fn revision_committing_first_admits_no_old_message_test() -> Nil {
  use context, run, conversation <- with_run
  use other <- support.with_database
  let finished = process.new_subject()
  let run_key = triggers.message_key(run.trigger_id, run.slot)
  let accept = fn(session, key, text, sandbox, choice) {
    case key == run_key {
      False -> context.accept_with_choice(session, key, text, sandbox, choice)
      True -> {
        let assert Ok(Nil) = {
          use tx <- storage.transaction(other, fn(error) { error })
          update(tx, run)
          process.spawn(fn() {
            process.send(
              finished,
              context.accept_with_choice(session, key, text, sandbox, choice),
            )
          })
          await_lock(tx, 200)
          Ok(Nil)
        }
        let assert Ok(receipt) = process.receive(finished, within: 3000)
        assert receipt == Error(sessions.TurnStopped)
        receipt
      }
    }
  }
  trigger_loop.pass(
    Context(..context, accept_with_choice: accept),
    now: first + 60,
  )
  let assert Ok([past]) =
    triggers.history(context.database, run.person_id, run.trigger_id)
  assert past.outcome == Some(triggers.Refused("stopped"))
  assert trigger_loop.heard_in(context, run.person_id, None, conversation)
    == Error(rights.NotFound)
}
