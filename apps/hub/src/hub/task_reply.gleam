//// An agent can write to its current card, never to a board of its choice.
//// The call id survives engine handoff. A reply does not enter the inbox.

import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/card_blocked
import hub/context.{type Context}
import hub/held_call.{type Call}
import hub/prerequisite_read
import hub/reply
import hub/send_record
import hub/send_reply
import hub/task_answer
import hub/task_delivery
import sessions
import storage
import task_comments
import task_threads.{type Run}
import tasks
import wisp.{type Response}

pub const tool = "task_comment"

/// The personal agent can start tasks during the turn, except in a temporary
/// one: beside a busy disk or on the disk of a card. The team agent needs an
/// existing task at claim time.
pub fn of_claim(
  context: Context,
  turn_id: String,
  team: Option(String),
  temporary: Bool,
  tools: List(String),
  next: fn(List(String)) -> Response,
) -> Response {
  let next = fn(tools) {
    use tools <- card_blocked.of_claim(context, turn_id, tools)
    prerequisite_read.of_claim(context, turn_id, tools, next)
  }
  case context.reports, team {
    [_, ..], _ -> next(tools)
    [], None if !temporary -> next([tool, ..tools])
    [], _ ->
      case task_threads.active(context.database, turn_id) {
        Ok([]) -> next(tools)
        Ok([_, ..]) -> next([tool, ..tools])
        Error(reason) -> task_answer.refused(reason)
      }
  }
}

fn arguments() -> decode.Decoder(#(Option(String), String)) {
  use task <- decode.optional_field(
    "task",
    None,
    decode.map(decode.string, Some),
  )
  use text <- decode.field("text", decode.string)
  use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
  case list.all(dict.keys(fields), fn(key) { key == "text" || key == "task" }) {
    True -> decode.success(#(task, text))
    False -> decode.failure(#(None, ""), "text and optional task")
  }
}

type Failure {
  Claim(sessions.Refusal)
  Card(tasks.Refusal)
}

pub fn run(context: Context, call: Call, person: String) -> Response {
  case json.parse(call.arguments, arguments()) {
    Error(_) ->
      send_reply.done("Not posted: give text and optionally a task id.")
    Ok(#(task, text)) ->
      case post(context, call, person, task, text) {
        Ok(_) -> send_reply.done("Comment posted.")
        Error(Claim(reason)) -> reply.refuse(reason)
        Error(Card(reason)) -> refused(reason)
      }
  }
}

fn refused(reason: tasks.Refusal) -> Response {
  case reason {
    tasks.IdReused -> send_reply.done(held_call.reused_text)
    tasks.Invalid(_) -> send_reply.done("Not posted: invalid comment text.")
    tasks.StaleClaim ->
      send_reply.done(
        "Not posted: give the id of a task started by this turn. Only the team's current task needs no id.",
      )
    tasks.UnknownTask
    | tasks.NotAllowed
    | tasks.Cycle
    | tasks.ClaimKeyReused
    | tasks.TryAgain
    | tasks.Failed(_) -> task_answer.refused(reason)
  }
}

fn post(
  context: Context,
  call: Call,
  person: String,
  task: Option(String),
  text: String,
) -> Result(tasks.Outcome, Failure) {
  let grant = call.grant
  use tx <- storage.transaction(context.database, fn(error) {
    Card(task_delivery.failed(error))
  })
  // Hold both the session and turn through the write, so Stop and reclaim
  // cannot pass between the engine's lease check and the task's lease check.
  use _ <- result.try(
    sessions.hold_claim(
      tx,
      grant.session_id,
      grant.turn_id,
      grant.claim_number,
      context.claim_seconds,
    )
    |> result.map_error(Claim),
  )
  use runs <- result.try(
    task_threads.active(tx, grant.turn_id) |> result.map_error(Card),
  )
  use run <- result.try(target(runs, task))
  case run.session_id == grant.session_id && run.starter == person {
    False -> Error(Card(tasks.StaleClaim))
    True ->
      task_comments.post(
        tx,
        run.board,
        run.task,
        run.claim_no,
        grant.turn_id,
        send_record.request_id(grant.turn_id, call.id),
        "agent",
        "agent",
        text,
        None,
      )
      |> result.map_error(Card)
  }
}

fn target(runs: List(Run), task: Option(String)) -> Result(Run, Failure) {
  case runs, task {
    [run], None ->
      case run.board {
        "team/" <> _ -> Ok(run)
        _ -> Error(Card(tasks.StaleClaim))
      }
    _, Some(id) ->
      list.find(runs, fn(run) { run.task == id })
      |> result.replace_error(Card(tasks.StaleClaim))
    _, None -> Error(Card(tasks.StaleClaim))
  }
}
