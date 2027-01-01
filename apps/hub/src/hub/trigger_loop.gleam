//// Each run rechecks its creator's rights off the HTTP path.
//// A single request key makes the message safe to repeat across hubs.

import audit
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/access
import hub/access_record
import hub/context.{type Context}
import hub/conversation_repeat
import hub/message_intake
import hub/record
import hub/run_delivery
import hub/trigger_message
import hub/web_providers
import people
import rights
import sessions
import storage
import trigger_loops
import triggers.{type Waiting}
import wisp

const every_ms = 2000

type Poll {
  Poll
  LoopsFinished
}

/// How long a run waits for a sign-in service or a database that gives no
/// answer. The same as for other work without a browser.
pub const gives_up_after_seconds = 21_600

/// What becomes of a run that was not sent now.
pub type Stays {
  /// Looked at again, until it is too late.
  Later
  Never(code: String)
  /// And nothing of this trigger starts until its person resumes it.
  Paused(code: String)
}

pub fn supervised(context: Context) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(context, period_ms: every_ms) })
}

pub fn start(
  context: Context,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(ticks: Subject(Poll)) {
    process.send_after(ticks, period_ms, Poll)
    actor.initialised(#(ticks, False)) |> Ok
  })
  |> actor.on_message(fn(state, message) {
    let #(ticks, checking) = state
    case message {
      LoopsFinished -> actor.continue(#(ticks, False))
      Poll -> {
        let #(now, _) =
          timestamp.system_time()
          |> timestamp.to_unix_seconds_and_nanoseconds
        web_providers.pass(context, "triggers not run", fn(context) {
          deliver(context, now)
        })
        process.send_after(ticks, period_ms, Poll)
        // A slow verdict must not delay ordinary deliveries.
        case checking {
          True -> Nil
          False -> {
            let _ =
              process.spawn_unlinked(fn() {
                let failed = "loop outcomes not checked"
                web_providers.pass(context, failed, fn(context) {
                  conversation_repeat.pass(context, now)
                })
                process.send(ticks, LoopsFinished)
              })
            Nil
          }
        }
        actor.continue(#(ticks, True))
      }
    }
  })
  |> actor.start
}

/// Adds the runs that are due at `now`, then sends those that wait.
pub fn pass(context: Context, now now: Int) -> Nil {
  deliver(context, now)
  conversation_repeat.pass(context, now)
}

fn deliver(context: Context, now: Int) -> Nil {
  let due = triggers.fire(context.database, now:)
  report("triggers not fired", due)
  let waiting = triggers.waiting(context.database)
  report("runs not read", waiting)
  list.each(result.unwrap(waiting, []), run(context, _))
}

fn report(failed: String, outcome: Result(a, storage.Failure)) -> Nil {
  case outcome {
    Ok(_) -> Nil
    Error(failure) ->
      wisp.log_warning(failed <> ": " <> string.inspect(failure))
  }
}

fn run(context: Context, waiting: Waiting) -> Nil {
  case send(context, waiting) {
    Ok(Some(decision)) -> record_outcome(context, waiting, decision)
    Ok(None) -> Nil
    Error(Later) if waiting.late_seconds <= gives_up_after_seconds -> Nil
    Error(Later) -> refuse(context, waiting, "no_answer", pause: False)
    Error(Never(code)) -> refuse(context, waiting, code, pause: False)
    Error(Paused(code)) -> refuse(context, waiting, code, pause: True)
  }
}

fn refuse(
  context: Context,
  waiting: Waiting,
  code: String,
  pause pause: Bool,
) -> Nil {
  case waiting.loop_session_id {
    Some(_) -> {
      record_outcome(context, waiting, audit.Denied)
      report(
        "run not ended",
        trigger_loops.refuse(
          context.database,
          waiting.trigger_id,
          waiting.slot,
          code,
        ),
      )
    }
    None -> {
      let ended = case pause {
        True ->
          triggers.pause_if_due(
            context.database,
            waiting.person_id,
            waiting.trigger_id,
            waiting.slot,
            code,
          )
        False ->
          triggers.refuse_if_due(
            context.database,
            waiting.trigger_id,
            waiting.slot,
            code,
          )
      }
      case ended {
        Ok(True) -> record_outcome(context, waiting, audit.Denied)
        Ok(False) -> Nil
        Error(_) as failure -> report("run not ended", failure)
      }
    }
  }
}

fn record_outcome(
  context: Context,
  waiting: Waiting,
  decision: audit.Outcome,
) -> Nil {
  record.keep(
    context,
    record.action(
      audit.Engine,
      Some(waiting.person_id),
      "trigger.run",
      "trigger/" <> waiting.trigger_id,
      decision,
    ),
  )
}

/// Stores the run's inbox entry, history and optional chat outbox together.
fn send(
  context: Context,
  waiting: Waiting,
) -> Result(Option(audit.Outcome), Stays) {
  use Nil <- result.try(may_start(context, waiting.person_id))
  use Nil <- result.try(may_use(context, waiting.person_id, waiting.team))
  let name = case waiting.conversation {
    Some(name) -> name
    // The same for every repeat of this run.
    None ->
      "trigger-"
      <> string.slice(waiting.trigger_id, 0, 16)
      <> "-"
      <> int.to_string(waiting.slot)
  }
  use sandbox_name <- result.try(case waiting.team {
    None -> Ok(waiting.person_id)
    Some(_) ->
      case access.sandbox(context) {
        Some(_) -> Ok(sessions.per_turn_sandbox)
        None -> Error(Never("no_sandbox"))
      }
  })
  use session_id <- result.try(conversation(context, waiting, name))
  use <- bool.guard(
    option.unwrap(waiting.loop_session_id, session_id) != session_id,
    Error(Never("conversation_gone")),
  )
  let message = trigger_message.make(waiting)
  let key = triggers.message_key(waiting.trigger_id, waiting.slot)
  let choice = case waiting.loop_session_id {
    Some(_) ->
      message_intake.Automation(message_intake.LoopTick(
        waiting.trigger_id,
        waiting.slot,
      ))
    None ->
      message_intake.Report(
        message_intake.Scheduled(waiting.trigger_id, waiting.slot),
        fn(tx, receipt) {
          run_delivery.finish_admission(
            tx,
            waiting,
            name,
            session_id,
            message,
            receipt,
            context.chats,
          )
        },
      )
  }
  use receipt <- result.map(
    context.accept_with_choice(session_id, key, message, sandbox_name, choice)
    |> result.map_error(not_accepted),
  )
  case receipt, waiting.loop_session_id {
    sessions.Replayed(_), None -> replayed_decision(context, waiting)
    sessions.Accepted(_), _ | sessions.Replayed(_), Some(_) ->
      Some(audit.Allowed)
  }
}

fn replayed_decision(
  context: Context,
  waiting: Waiting,
) -> Option(audit.Outcome) {
  // Intake may have settled a legacy due run as refused without sending it.
  case triggers.was_sent(context.database, waiting.trigger_id, waiting.slot) {
    Ok(Some(True)) -> Some(audit.Allowed)
    Ok(Some(False)) -> Some(audit.Denied)
    Ok(None) -> {
      wisp.log_warning("no settled decision for a replayed trigger run")
      None
    }
    Error(_) as failure -> {
      report("replayed trigger decision not read", failure)
      None
    }
  }
}

fn not_accepted(refusal: sessions.Refusal) -> Stays {
  case message_intake.not_accepted(refusal) {
    message_intake.Retry -> Later
    message_intake.Pause(code) -> Paused(code)
    message_intake.Refuse(code) -> {
      wisp.log_warning("trigger not accepted: " <> string.inspect(refusal))
      Never(code)
    }
  }
}

pub const with_data = trigger_message.with_data

pub fn may_start(context: Context, person_id: String) -> Result(Nil, Stays) {
  case context.may_start(person_id) {
    Ok(people.MayStart) -> Ok(Nil)
    Ok(people.AskAgain) | Ok(people.NoAnswer(..)) -> Error(Later)
    Error(people.TryAgain(..)) -> Error(Later)
    Error(people.PersonDisabled) -> Error(Paused("person_disabled"))
    Error(people.NotSignedIn) -> Error(Never("not_allowed_while_away"))
    Error(people.AttemptRefused)
    | Error(people.ProviderRefused(..))
    | Error(people.AwaitingApproval)
    | Error(people.UnknownPerson)
    | Error(people.LocalUser)
    | Error(people.Failed(..)) -> Error(Never("person_not_allowed"))
  }
}

fn may_use(
  context: Context,
  person_id: String,
  team: Option(String),
) -> Result(Nil, Stays) {
  use team <- given(team)
  context.conversations.may_use(person_id, "team/" <> team)
  |> result.map_error(stays(_, "not_in_team"))
}

fn given(
  team: Option(String),
  next: fn(String) -> Result(Nil, Stays),
) -> Result(Nil, Stays) {
  case team {
    Some(team) -> next(team)
    None -> Ok(Nil)
  }
}

/// A conversation that was named has to be there: none is begun in its place.
fn conversation(
  context: Context,
  waiting: Waiting,
  name: String,
) -> Result(String, Stays) {
  let person = waiting.person_id
  let new = waiting.conversation == None
  use <- bool.lazy_guard(new, fn() {
    case waiting.team {
      None -> access.conversation(context, person, name)
      Some(team) -> {
        let id =
          crypto.strong_random_bytes(16)
          |> bit_array.base16_encode
          |> string.lowercase
        context.conversations.open_team(person, team, name, id)
      }
    }
    |> recorded(context, person, _)
  })
  heard_in(context, person, waiting.team, name)
  |> recorded(context, person, _)
}

/// Require a message, since every name resolves to a session for the local user.
pub fn heard_in(
  context: Context,
  person_id: String,
  team: Option(String),
  name: String,
) -> Result(String, rights.Refusal) {
  use session_id <- result.try(case team {
    None -> access.existing_conversation(context, person_id, name)
    Some(team) -> context.conversations.find_team(person_id, team, name)
  })
  case sessions.read_session(context.turns, session_id:) {
    Ok([_, ..]) -> Ok(session_id)
    Ok([]) -> Error(rights.NotFound)
    Error(refusal) ->
      case refusal == sessions.UnknownSession {
        True -> Error(rights.NotFound)
        False -> Error(rights.TryAgain)
      }
  }
}

fn recorded(
  context: Context,
  person: String,
  found: Result(String, rights.Refusal),
) -> Result(String, Stays) {
  case access_record.conversation(context, person, found), found {
    Ok(Nil), Ok(session_id) -> Ok(session_id)
    Error(_), Ok(_) -> Error(Later)
    _, Error(refusal) -> Error(stays(refusal, "conversation_gone"))
  }
}

fn stays(refusal: rights.Refusal, code: String) -> Stays {
  case refusal {
    rights.TryAgain -> Later
    rights.NotFound
    | rights.Denied
    | rights.Invalid(..)
    | rights.TeamExists
    | rights.RoleChanged
    | rights.LastAdministrator
    | rights.AdministratorExists
    | rights.Failed(..) -> Never(code)
  }
}
