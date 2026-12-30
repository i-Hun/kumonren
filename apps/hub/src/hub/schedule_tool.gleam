//// The tool `schedule` of a turn: the agent of a person lists, makes and
//// removes their triggers that start at a time. A change waits for a yes where
//// the level of the installation or the person asks, and in Limited mode where
//// something from outside reached the conversation. Events are not made here:
//// their secret would stay in the conversation.

import api_keys
import audit
import gleam/bool
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/access
import hub/context.{type Context}
import hub/gateway
import hub/held_call.{type Allowed, type Call}
import hub/key_session
import hub/memory_consent
import hub/outside
import hub/person_calls
import hub/record
import hub/reply
import hub/run_delivery
import hub/schedule_input
import hub/schedule_text
import hub/send_reply
import hub/trigger_body
import hub/turn_access
import hub/unasked
import person_autonomy.{Sched}
import pog
import storage
import trigger_loops
import triggers
import wisp.{type Response}

pub const tool = memory_consent.schedule_tool

const shape_text =
  "not done: the arguments must be an object with \"action\": \"list\", \"add\" or \"remove\", and the fields of that action"

const hidden_text =
  "not done: the call holds invisible or direction-changing characters, and nobody could see what is kept"

type Done {
  Changed(text: String, action: audit.Action)
  Answered(text: String)
}

type Failure {
  NotStored(storage.Failure)
  DecisionNotRecorded
}

/// Only the own agent of a person, in a conversation that no key of a program
/// pays, and none where reports are compared.
pub fn offered(
  context: Context,
  session_id: String,
  team: Option(String),
) -> Result(List(String), access.Obstacle) {
  case context.reports, team {
    [_, ..], _ | [], Some(_) -> Ok([])
    [], None ->
      case api_keys.payer(context.database, session_id:) {
        Ok(None) -> Ok([tool])
        Ok(Some(_)) -> Ok([])
        Error(trouble) -> {
          key_session.log(trouble)
          Error(access.Unknown)
        }
      }
  }
}

/// Runs a call that the grant of the turn has.
pub fn run(context: Context, call: Call) -> Response {
  use right <- turn_access.require_claim(context, call.grant)
  let person = right.person
  case json.parse(call.arguments, schedule_input.decoder()) {
    Error(_) -> send_reply.done(shape_text)
    Ok(wanted) ->
      case wanted.action, wanted.id {
        "list", _ ->
          answer(context, {
            use listed <- result.map(
              triggers.of_person(context.database, person)
              |> result.map_error(NotStored),
            )
            Answered(schedule_text.lines(listed))
          })
        "add", _ -> {
          let name = option.unwrap(wanted.name, "")
          let prompt = option.unwrap(wanted.prompt, "")
          case wanted.timing {
            schedule_input.Loop(Error(schedule_input.InvalidLoop)) ->
              refused("invalid_loop")
            schedule_input.Loop(Ok(settings)) ->
              add_loop(context, person, call, name, prompt, settings)
            schedule_input.Timed(ordinary) ->
              add(context, person, call, name, prompt, ordinary)
          }
        }
        "remove", Some(id) ->
          changed(context, person, call, fn(db) { remove(db, person, id) })
        _, _ -> send_reply.done(shape_text)
      }
  }
}

fn now() -> Int {
  timestamp.to_unix_seconds_and_nanoseconds(timestamp.system_time()).0
}

/// Nobody is asked about a schedule that cannot be kept.
fn add(
  context: Context,
  person: String,
  call: Call,
  name: String,
  prompt: String,
  ordinary: schedule_input.Ordinary,
) -> Response {
  let conversation = case ordinary.here == Some(True) {
    True -> here(context, person, call.grant.session_id) |> result.map(Some)
    False -> Ok(None)
  }
  let plan = trigger_body.plan(ordinary.at, ordinary.cron, ordinary.zone, None)
  let boxed = case ordinary.script, access.sandbox(context) {
    Some(_), None -> False
    Some(_), Some(_) | None, Some(_) | None, None -> True
  }
  case conversation, plan {
    Error(NotNamed), Ok(_) | Error(NotNamed), Error(trigger_body.NoPlan(_)) ->
      reply.problem("try_again", 503)
    Ok(_), Error(trigger_body.NoPlan(code)) -> refused(code)
    Ok(conversation), Ok(plan) -> {
      use <- bool.lazy_guard(!boxed, fn() { refused("no_sandbox") })
      use report <- reporting(
        context,
        person,
        option.unwrap(ordinary.report, "kept"),
      )
      let draft =
        triggers.draft(
          None,
          name,
          prompt,
          conversation,
          plan,
          ordinary.script,
          report,
        )
      let checked = triggers.check(context.database, draft, now: now())
      use db, id <- create_checked(context, person, call, checked)
      triggers.create_as(db, id:, person_id: person, draft:, now: now())
    }
  }
}

fn add_loop(
  context: Context,
  person: String,
  call: Call,
  name: String,
  prompt: String,
  settings: trigger_loops.Settings,
) -> Response {
  let session_id = call.grant.session_id
  case here(context, person, session_id) {
    Error(NotNamed) -> reply.problem("try_again", 503)
    Ok(conversation) -> {
      let checked =
        trigger_loops.check(
          context.database,
          name:,
          prompt:,
          settings:,
          now: now(),
        )
      use db, id <- create_checked(context, person, call, checked)
      trigger_loops.create(
        db,
        id:,
        person_id: person,
        name:,
        prompt:,
        conversation:,
        session_id:,
        settings:,
        now: now(),
      )
    }
  }
}

fn create_checked(
  context: Context,
  person: String,
  call: Call,
  checked: Result(Nil, triggers.NotCreated),
  create: fn(pog.Connection, String) -> Result(Bool, triggers.NotCreated),
) -> Response {
  case checked {
    Error(triggers.Invalid(invalid)) -> refused(triggers.code(invalid))
    Error(triggers.TooMany) -> refused("too_many_triggers")
    Error(triggers.NotStored(failure)) ->
      answer(context, Error(NotStored(failure)))
    Ok(Nil) ->
      changed(context, person, call, fn(db) {
        let id = schedule_text.id(call.grant.turn_id, call.id)
        created(person, id, create(db, id))
      })
  }
}

/// Goes on with a report that the person can get.
fn reporting(
  context: Context,
  person: String,
  name: String,
  next: fn(triggers.Report) -> Response,
) -> Response {
  case triggers.report_named(name) {
    Error(_) -> refused("invalid_report")
    Ok(report) ->
      case run_delivery.ready(context, person, report) {
        Ok(Nil) -> next(report)
        Error(run_delivery.NotReady(code)) -> refused(code)
        Error(run_delivery.NotRead) -> reply.problem("try_again", 503)
      }
  }
}

fn refused(code: String) -> Response {
  send_reply.done("not scheduled: " <> code)
}

/// The name of the conversation was not read.
type NotNamed {
  NotNamed
}

/// The name of the conversation of this session.
fn here(
  context: Context,
  person: String,
  session_id: String,
) -> Result(String, NotNamed) {
  case access.is_local(person) {
    True -> Ok(session_id)
    False -> {
      use owned <- result.try(
        context.conversations.of_person(person)
        |> result.replace_error(NotNamed),
      )
      list.find(owned, fn(one) { one.0 == session_id })
      |> result.map(fn(one) { one.1 })
      |> result.replace_error(NotNamed)
    }
  }
}

fn created(
  person: String,
  id: String,
  outcome: Result(Bool, triggers.NotCreated),
) -> Result(Done, Failure) {
  case outcome {
    Ok(True) ->
      Ok(Changed("scheduled, id: " <> id, entry(person, id, "trigger.create")))
    Ok(False) -> Ok(Answered("scheduled, id: " <> id))
    Error(triggers.Invalid(invalid)) ->
      Ok(Answered("not scheduled: " <> triggers.code(invalid)))
    Error(triggers.TooMany) -> Ok(Answered("not scheduled: too_many_triggers"))
    Error(triggers.NotStored(failure)) -> Error(NotStored(failure))
  }
}

fn remove(
  database: pog.Connection,
  person: String,
  id: String,
) -> Result(Done, Failure) {
  case triggers.remove_changed(database, person, id) {
    Ok(Some(True)) ->
      Ok(Changed("removed", entry(person, id, "trigger.remove")))
    Ok(Some(False)) -> Ok(Answered("removed"))
    Ok(None) -> Ok(Answered("not removed: there is no such schedule"))
    Error(failure) -> Error(NotStored(failure))
  }
}

fn entry(person: String, id: String, name: String) -> audit.Action {
  let actor = audit.Person(person)
  record.action(actor, None, name, "trigger/" <> id, audit.Allowed)
}

fn content(context: Context, done: Done) -> String {
  case done {
    Changed(text:, action:) -> {
      record.keep(context, action)
      text
    }
    Answered(text) -> text
  }
}

fn answer(context: Context, outcome: Result(Done, Failure)) -> Response {
  case outcome {
    Ok(done) -> send_reply.done(content(context, done))
    Error(failure) -> {
      wisp.log_warning("schedule: " <> detail(failure))
      reply.problem("try_again", 503)
    }
  }
}

fn detail(failure: Failure) -> String {
  case failure {
    NotStored(stored) -> string.inspect(stored)
    DecisionNotRecorded -> "card decision not recorded"
  }
}

/// At once where nobody asks, else only when the person allows it.
fn changed(
  context: Context,
  person: String,
  call: Call,
  change: fn(pog.Connection) -> Result(Done, Failure),
) -> Response {
  use asked <- held_call.asked(context, call)
  use governed <- person_calls.governed(context, call.grant.session_id)
  let settled = asked != None || !person_calls.leaves(governed, Sched)
  let session_id = call.grant.session_id
  case unasked.way(context, session_id, governed, settled:) {
    Error(unread) -> {
      wisp.log_warning("schedule: " <> outside.detail(unread))
      reply.problem("try_again", 503)
    }
    // As `held_call` refuses it where a person is asked.
    Ok(unasked.AtOnce(outside:)) ->
      case gateway.hides(call.arguments) {
        True -> send_reply.done(hidden_text)
        False ->
          answer(context, {
            // Commit the change and its decision together, or neither.
            use tx <- storage.transaction(context.database, NotStored)
            use done <- result.try(change(tx))
            case done {
              Changed(..) ->
                unasked.record_call(
                  tx,
                  governed,
                  Sched,
                  call,
                  person:,
                  outside:,
                )
                |> result.replace_error(DecisionNotRecorded)
                |> result.replace(done)
              Answered(_) -> Ok(done)
            }
          })
      }
    Ok(unasked.AskFirst) -> {
      use allowed <- held_call.run(
        context,
        call,
        view: held_call.view(call.arguments),
      )
      once_allowed(context, call, allowed, change)
    }
  }
}

/// The yes is used up first, as for `send`.
fn once_allowed(
  context: Context,
  call: Call,
  allowed: Allowed,
  change: fn(pog.Connection) -> Result(Done, Failure),
) -> Response {
  case held_call.begin(context, call, allowed) {
    Error(failure) -> held_call.not_begun(context, call, failure)
    Ok(Nil) ->
      held_call.finish(context, call, allowed, case change(context.database) {
        Ok(done) -> Some(content(context, done))
        Error(failure) -> {
          wisp.log_error("schedule: " <> detail(failure))
          None
        }
      })
  }
}
