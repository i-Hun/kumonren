//// The checkpoints of the turns of a conversation with the own agent of a
//// person: list them, show what changed since one, and restore it.
//// They lie in the sandbox of the person, which their conversations share. The
//// hub asks the launcher with its own token, and its commands change nothing
//// of what the sandbox may reach.

import agent_checkpoints as checkpoints
import audit
import ffi
import gleam/bit_array
import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/clock
import hub/context.{type Context}
import hub/file_api
import hub/person_answers
import hub/record
import hub/reply
import people.{type Person}
import storage
import turn_sessions
import wisp.{type Response}

/// Characters of a message that stand for its turn.
const excerpt = 120

/// Time for the launcher to make a stopped sandbox run.
const start_ms = 90_000

const state_ms = 10_000

/// The way there and back, on top of the time of the command.
const spare_ms = 30_000

type Box {
  Box(url: String, token: String, name: String)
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
  use <- bool.guard(team, answer([]))
  let listed = {
    use box <- result.try(box(context, person))
    use made <- result.try(ready(box))
    case made {
      False -> Ok([])
      True ->
        run(box, checkpoints.list_all())
        |> result.map(fn(ran) { checkpoints.parse_list(ran.0) })
    }
  }
  case listed {
    Error(problem) -> refuse(problem)
    Ok(saved) -> {
      let turns = list.map(saved, fn(one) { one.turn_id }) |> list.unique
      use messages <- of_session(context, session_id, turns)
      answer(shown(saved, messages))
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
  let found = {
    use box <- result.try(box(context, person))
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
  case box(context, person) {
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
      let turn_id = case string.split_once(id, ".undo-") {
        Ok(#(turn_id, _)) -> turn_id
        Error(Nil) -> id
      }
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
  let message = file_api.without_files(message)
  json.object([
    #("id", json.string(one.name)),
    #("time", json.int(one.time)),
    #("message", json.string(string.slice(message, 0, excerpt))),
    #("before_restore", json.bool(one.before_restore)),
  ])
}

fn answer(checkpoints: List(json.Json)) -> Response {
  reply.ok([#("checkpoints", json.preprocessed_array(checkpoints))], 200)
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

fn box(context: Context, person: Person) -> Result(Box, Problem) {
  case access.sandbox(context), context.launcher_token {
    Some(sandbox), Some(token) ->
      Ok(Box(sandbox.url, token, sandbox.name_of(person.id)))
    None, _ | _, None -> Error(NoLauncher)
  }
}

/// Whether there is a sandbox, running now. A stopped one is started. None is
/// made here, and a broken one is left to a turn, which knows the image and size
/// of its agent.
fn ready(box: Box) -> Result(Bool, Problem) {
  use state <- result.try(state(box))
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

fn address(box: Box, action: String) -> String {
  box.url <> "/v1/sandboxes/" <> box.name <> action
}

fn headers(box: Box) -> List(#(String, String)) {
  [#("authorization", "Bearer " <> box.token), #("connection", "close")]
}

fn state(box: Box) -> Result(String, Problem) {
  let reply =
    ffi.http_request(
      ffi.HttpGet,
      url: address(box, ""),
      headers: headers(box),
      timeout_ms: state_ms,
    )
  case reply {
    Ok(#(200, _, body)) ->
      json.parse_bits(body, decode.at(["state"], decode.string))
      |> result.replace_error(Unreachable)
    Ok(_) | Error(_) -> Error(Unreachable)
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
      url: address(box, ""),
      headers: headers(box),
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
  let body =
    json.object([
      #("command", json.string(command)),
      #("timeout_seconds", json.int(checkpoints.seconds)),
    ])
    |> json.to_string
    |> bit_array.from_string
  let reply =
    ffi.http_post(
      url: address(box, "/looks"),
      headers: headers(box),
      content_type: "application/json",
      body:,
      timeout_ms: checkpoints.seconds * 1000 + spare_ms,
    )
  let decoder = {
    use code <- decode.field("exit_code", decode.int)
    use timed_out <- decode.field("timed_out", decode.bool)
    use cut <- decode.field("cut", decode.bool)
    use output <- decode.field("output", decode.string)
    decode.success(#(code, timed_out, cut, output))
  }
  case reply {
    Ok(#(200, _, body)) ->
      case json.parse_bits(body, decoder) {
        Ok(#(_, True, _, _)) | Error(_) -> Error(Unreachable)
        Ok(#(0, False, cut, output)) -> Ok(#(output, cut))
        Ok(#(code, False, _, _)) if code == checkpoints.no_git -> Error(NoGit)
        Ok(#(code, False, _, _)) if code == checkpoints.unknown -> Error(Unknown)
        Ok(#(code, False, _, output)) ->
          Error(Failed("exit " <> int.to_string(code) <> ": " <> output))
      }
    Ok(_) | Error(_) -> Error(Unreachable)
  }
}
