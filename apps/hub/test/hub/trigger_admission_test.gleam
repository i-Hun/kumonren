//// A distribution update and a due run meet at inbox admission.

import audit
import exception
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/timestamp
import hub/action_log_support
import hub/company_people
import hub/context.{type Context, Context}
import hub/mattermost_support
import hub/message_intake
import hub/sql
import hub/support
import hub/trigger_loop
import mattermost
import pog
import rights
import session_queue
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

pub fn a_cancelled_legacy_run_is_refused_without_a_chat_result_test() -> Nil {
  use hub <- mattermost_support.hub
  let person = mattermost_support.linked(hub)
  mattermost_support.pass(hub, person, [
    mattermost_support.post(person, "/start"),
  ])
  let context =
    mattermost_support.with_mattermost(hub, [person.channel], [], fn(_, _) {
      Ok(Nil)
    })
  let session = mattermost_support.session(hub, person)
  let assert Ok(_) =
    context.accept_message(
      session,
      support.fresh("verify59_working"),
      "Working",
      person.id,
    )
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let draft =
    triggers.draft(
      None,
      support.fresh("verify59_legacy"),
      "What is new?",
      Some("mattermost"),
      triggers.once(now - 5),
      None,
      triggers.chat,
    )
  let assert Ok(id) = triggers.create(hub.database, person.id, draft, now - 9)
  let assert Ok(_) = triggers.fire(hub.database, now:)
  let assert Ok(waiting) = triggers.waiting(hub.database)
  let assert Ok(run) = list.find(waiting, fn(run) { run.trigger_id == id })
  let key = triggers.message_key(id, run.slot)
  let accept = fn(session, request_key, text, sandbox, choice) {
    case request_key == key {
      False ->
        context.accept_with_choice(session, request_key, text, sandbox, choice)
      True -> {
        // The old worker committed the inbox before it finalized the run.
        let assert Ok(sessions.Accepted(_)) =
          context.accept_with_choice(
            session,
            request_key,
            text,
            sandbox,
            message_intake.Automation(message_intake.Scheduled(id, run.slot)),
          )
        Error(sessions.TryAgain)
      }
    }
  }
  trigger_loop.pass(Context(..context, accept_with_choice: accept), now:)
  let assert Ok([before]) = triggers.history(hub.database, person.id, id)
  assert before.outcome == None
  let assert [_, queued] = mattermost_support.entries(hub, person)
  assert session_queue.cancel(hub.database, session, queued.sequence) == Ok(Nil)
  let before_audit = action_log_support.mark(hub.database)

  trigger_loop.pass(context, now:)

  let assert Ok([after]) = triggers.history(hub.database, person.id, id)
  assert after.outcome == Some(triggers.Refused("message_cancelled"))
  let post = "run-" <> id <> "-" <> int.to_string(run.slot)
  assert mattermost.is_handled(hub.store, post) == Ok(False)
  let recorded =
    action_log_support.after(hub.database, before_audit)
    |> action_log_support.targeting("trigger/" <> id)
    |> action_log_support.named("trigger.run")
    |> action_log_support.who
  assert recorded
    == [#("trigger.run", audit.Engine, Some(person.id), audit.Denied)]
}
