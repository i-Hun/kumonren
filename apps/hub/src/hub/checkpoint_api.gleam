//// The checkpoints of the turns of a conversation with the own agent of a
//// person: list them, show what changed since one, and restore it.
//// They lie in the sandbox of the person, which their conversations share, or on
//// the disk of the card that the conversation works on. The hub asks the launcher
//// with its own token, and its commands change nothing of what the sandbox may
//// reach.

import agent_checkpoints as checkpoints
import audit
import ffi
import gleam/bit_array
import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/clock
import hub/context.{type Context}
import hub/file_api
import hub/person_answers
import hub/record
import hub/reply
import hub/sandbox_look.{type Box, Box, Report}
import people.{type Person}
import storage
import task_disks
import turn_sessions
import wisp.{type Response}

/// Characters of a message that stand for its turn.
const excerpt_length = 120

/// Time for the launcher to make a stopped sandbox run.
const start_ms = 90_000

/// The way there and back, on top of the time of the command.
const spare_ms = 30_000

/// The disk of a card.
type Card {
  Card(disk: String, task_id: String)
}

/// Why the sandbox did not do it.
type Problem {
  NoLauncher
  NoGit
  Unknown
  Failed(detail: String)
  Unreachable
}

pub fn index(
  context: Context,
  person: Person,
  session_id: String,
  _: List(String),
) -> Response {
  use team <- of_team(context, session_id)
  use <- bool.guard(team, answer(None, [], []))
  use card <- card_of(context, person, session_id)
  let listed = {
    use box <- result.try(box(context, person, card))
    use made <- result.try(ready(box))
    case made {
      False -> Ok("")
      True -> run(box, checkpoints.list_all()) |> result.map(fn(ran) { ran.0 })
    }
  }
  case listed {
    Error(problem) -> refuse(problem)
    Ok(output) -> {
      let saved = checkpoints.parse_list(output)
      let missed = checkpoints.parse_missed(output)
      let turns =
        list.append(
          list.map(saved, fn(one) { one.turn_id }),
          list.map(missed, fn(one) { one.turn_id }),
        )
        |> list.unique
      use messages <- of_session(context, session_id, turns)
      answer(
        option.map(card, fn(card) { card.task_id }),
        shown(saved, messages),
        not_saved(missed, messages),
      )
    }
  }
}

pub fn read(
  context: Context,
  person: Person,
  session_id: String,
  values: List(String),
) -> Response {
  use id, _ <- own(context, session_id, values)
  use card <- card_of(context, person, session_id)
  let found = {
    use box <- result.try(box(context, person, card))
    use Nil <- result.try(running(box))
    run(box, checkpoints.changes(id))
  }
  case found {
    Error(problem) -> refuse(problem)
    Ok(#(output, cut)) -> {
      let changes = checkpoints.parse_changes(output)
      let files =
        json.array(changes.files, fn(file) {
          json.object([
            #("status", json.string(file.status)),
            #("path", json.string(file.path)),
          ])
        })
      reply.ok(
        [
          #("files", files),
          #("patch", json.string(changes.patch)),
          #("cut", json.bool(cut || changes.cut)),
        ],
        200,
      )
    }
  }
}

pub fn restore(
  context: Context,
  person: Person,
  session_id: String,
  values: List(String),
) -> Response {
  use id, turn_id <- own(context, session_id, values)
  use card <- card_of(context, person, session_id)
  case box(context, person, card) {
    Error(problem) -> refuse(problem)
    Ok(box) -> {
      use <- idle(context, box.name)
      let undo =
        turn_id
        <> ".undo-"
        <> int.to_string(clock.unix_seconds())
        <> int.to_string(int.random(1_000_000))
      let restored = {
        use Nil <- result.try(running(box))
        run(box, checkpoints.restore(id, undo:))
      }
      case restored {
        Error(problem) -> refuse(problem)
        Ok(_) -> {
          record.keep(
            context,
            record.action(
              audit.Person(person.id),
              None,
              "checkpoint.restore",
              "turn/" <> turn_id,
              audit.Allowed,
            ),
          )
          reply.ok([], 200)
        }
      }
    }
  }
}

/// A turn must not have its files changed under it, also one of another
/// conversation of the person.
fn idle(context: Context, name: String, next: fn() -> Response) -> Response {
  case turn_sessions.sandbox_busy(context.database, name) {
    Ok(False) -> next()
    Ok(True) -> reply.problem("turn_running", 409)
    Error(failure) -> not_read(failure)
  }
}

/// Only a checkpoint of a turn of this conversation, by a safe name. Any other
/// looks as if it did not exist, and does not reach the sandbox. `next` gets
/// the name and the turn.
fn own(
  context: Context,
  session_id: String,
  values: List(String),
  next: fn(String, String) -> Response,
) -> Response {
  use team <- of_team(context, session_id)
  case values, team {
    [id, ..], False -> {
      let turn_id = checkpoints.turn_of(id)
      use <- bool.guard(!checkpoints.is_name(id), refuse(Unknown))
      use messages <- of_session(context, session_id, [turn_id])
      case dict.has_key(messages, turn_id) {
        True -> next(id, turn_id)
        False -> refuse(Unknown)
      }
    }
    [], _ | _, True -> refuse(Unknown)
  }
}

/// The card whose disk the conversation works on. Without one it works on the
/// disk of the person. The card is one of this person: see `turn_sandbox.is_own`.
fn card_of(
  context: Context,
  person: Person,
  session_id: String,
  next: fn(Option(Card)) -> Response,
) -> Response {
  let found = {
    use disk <- result.try(turn_sessions.sandbox(context.database, session_id))
    task_disks.card(context.database, "person/" <> person.id, disk)
    |> result.map(option.map(_, Card(disk, _)))
  }
  case found {
    Ok(card) -> next(card)
    Error(failure) -> not_read(failure)
  }
}

/// A team agent has a sandbox for each turn, which goes with its files.
fn of_team(
  context: Context,
  session_id: String,
  next: fn(Bool) -> Response,
) -> Response {
  case context.conversations.right(session_id) {
    Ok(right) -> next(right.team != None)
    Error(refusal) -> person_answers.refused(refusal)
  }
}

fn of_session(
  context: Context,
  session_id: String,
  turn_ids: List(String),
  next: fn(Dict(String, String)) -> Response,
) -> Response {
  case turn_sessions.openings(context.database, session_id, turn_ids) {
    Ok(messages) -> next(messages)
    Error(failure) -> not_read(failure)
  }
}

fn not_read(failure: storage.Failure) -> Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(name:) -> reply.defect("checkpoints: " <> name)
    storage.Defect(detail:) -> reply.defect("checkpoints: " <> detail)
  }
}

fn shown(
  saved: List(checkpoints.Saved),
  messages: Dict(String, String),
) -> List(json.Json) {
  use one <- list.filter_map(saved)
  use message <- result.map(dict.get(messages, one.turn_id))
  json.object([
    #("id", json.string(one.name)),
    #("turn_id", json.string(one.turn_id)),
    #("time", json.int(one.time)),
    #("message", excerpt(message)),
    #("before_restore", json.bool(one.before_restore)),
  ])
}

/// The tries of these turns that saved nothing.
fn not_saved(
  missed: List(checkpoints.Missed),
  messages: Dict(String, String),
) -> List(json.Json) {
  use one <- list.filter_map(missed)
  use message <- result.map(dict.get(messages, one.turn_id))
  json.object([
    #("turn_id", json.string(one.turn_id)),
    #("time", json.int(one.time)),
    #("message", excerpt(message)),
    #("too_large", json.bool(one.too_large)),
  ])
}

fn excerpt(message: String) -> json.Json {
  file_api.without_files(message)
  |> string.slice(0, excerpt_length)
  |> json.string
}

fn answer(
  task_id: Option(String),
  checkpoints: List(json.Json),
  missed: List(json.Json),
) -> Response {
  reply.ok(
    [
      #("checkpoints", json.preprocessed_array(checkpoints)),
      #("missed", json.preprocessed_array(missed)),
      #("task_id", json.nullable(task_id, json.string)),
    ],
    200,
  )
}

fn refuse(problem: Problem) -> Response {
  case problem {
    NoLauncher -> reply.problem("no_sandbox", 409)
    Unknown -> reply.problem("unknown_checkpoint", 404)
    NoGit -> reply.problem("no_git", 409)
    Failed(detail:) -> {
      wisp.log_warning("checkpoints: " <> detail)
      reply.problem("checkpoint_failed", 409)
    }
    Unreachable -> reply.problem("try_again", 503)
  }
}

fn box(
  context: Context,
  person: Person,
  card: Option(Card),
) -> Result(Box, Problem) {
  case access.sandbox(context), context.launcher_token {
    Some(sandbox), Some(token) ->
      case card {
        Some(card) -> Ok(Box(sandbox.url, token, card.disk))
        None -> Ok(Box(sandbox.url, token, sandbox.name_of(person.id)))
      }
    None, _ | _, None -> Error(NoLauncher)
  }
}

/// Whether there is a sandbox, running now. A stopped one is started. None is
/// made here, and a broken one is left to a turn, which knows the image and size
/// of its agent.
fn ready(box: Box) -> Result(Bool, Problem) {
  use state <- result.try(
    sandbox_look.state(box) |> result.replace_error(Unreachable),
  )
  case state {
    "running" -> Ok(True)
    "absent" -> Ok(False)
    "stopped" | "changing" -> start(box) |> result.replace(True)
    _ -> Error(Unreachable)
  }
}

/// A sandbox that was never made has no checkpoint.
fn running(box: Box) -> Result(Nil, Problem) {
  use made <- result.try(ready(box))
  case made {
    True -> Ok(Nil)
    False -> Error(Unknown)
  }
}

/// With no host: the commands of the looks run git on files that the agent can
/// write. The next turn gets its own hosts again.
fn start(box: Box) -> Result(Nil, Problem) {
  let none = json.object([#("hosts", json.array([], json.string))])
  let reply =
    ffi.http_request(
      ffi.HttpPut(
        "application/json",
        bit_array.from_string(json.to_string(none)),
      ),
      url: sandbox_look.address(box, ""),
      headers: sandbox_look.headers(box),
      timeout_ms: start_ms,
    )
  case reply {
    Ok(#(204, _, _)) -> Ok(Nil)
    Ok(_) | Error(_) -> Error(Unreachable)
  }
}

/// The output of a command that ended well, and whether its end is gone. A
/// `look` runs it, because a command of an administrator would give the sandbox
/// every host of the operator.
fn run(box: Box, command: String) -> Result(#(String, Bool), Problem) {
  case
    sandbox_look.run(
      box,
      command,
      checkpoints.seconds,
      checkpoints.seconds * 1000 + spare_ms,
    )
  {
    Ok(Report(timed_out: True, ..)) | Error(_) -> Error(Unreachable)
    Ok(Report(exit_code: 0, cut:, output:, ..)) -> Ok(#(output, cut))
    Ok(Report(exit_code:, ..)) if exit_code == checkpoints.no_git -> Error(NoGit)
    Ok(Report(exit_code:, ..)) if exit_code == checkpoints.unknown ->
      Error(Unknown)
    Ok(Report(exit_code:, output:, ..)) ->
      Error(Failed("exit " <> int.to_string(exit_code) <> ": " <> output))
  }
}
