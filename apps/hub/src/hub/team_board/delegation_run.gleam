//// What one attempt of a lead or an executor did and is doing, for the screen of
//// a task. Checks no right: the caller decides who sees it.

import delegation
import files
import gleam/bool
import gleam/dict
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import history
import hub/answer
import hub/answer_note
import hub/conversation_activity
import hub/executor_context
import hub/file_api
import hub/task_delivery
import hub/task_json
import hub/team_board/shared.{type Board, type Problem}
import session_activity
import sessions
import storage
import tasks
import turn_costs

/// A failed read of a store, as the board reports it.
pub fn stored(found: Result(a, storage.Failure)) -> Result(a, Problem) {
  result.map_error(found, task_delivery.failed) |> shared.refusable
}

/// What an attempt did and what it is doing. `text` says that the person may
/// read here what it wrote. `leads` are the turns, besides its own, that may
/// have paid for its requests.
pub fn of(
  board: Board,
  session: String,
  name: String,
  turn: Option(sessions.Turn),
  leads: List(String),
  instructions: String,
  text: Bool,
) -> Result(Json, Problem) {
  let db = board.context.database
  use activity <- result.try(stored(session_activity.read(db, [session])))
  let latest =
    list.first(activity)
    |> result.map(fn(found) { found.turn })
    |> option.from_result
  let id = option.map(turn, fn(turn) { turn.turn_id })
  // A person may have continued the conversation after the attempt ended.
  let followup = case latest, id {
    Some(found), Some(id) if found.turn_id != id -> Some(found.phase)
    _, _ -> None
  }
  let live = case latest {
    Some(session_activity.Turn(turn_id, session_activity.Running))
    | Some(session_activity.Turn(turn_id, session_activity.Waiting)) ->
      Some(turn_id)
    Some(session_activity.Turn(_, session_activity.Stopping))
    | Some(session_activity.Turn(_, session_activity.Stopped))
    | Some(session_activity.Turn(_, session_activity.Done))
    | Some(session_activity.Turn(_, session_activity.Failed))
    | None -> None
  }
  let ids = option.values([id])
  use times <- result.try(stored(session_activity.turn_seconds(db, ids)))
  use tokens <- result.try(
    stored(turn_costs.tokens(db, ids, payers: list.append(ids, leads))),
  )
  use waits <- result.try(waits(board, latest, live))
  use tool <- result.try(tool(board, live))
  let used =
    option.then(id, fn(id) { dict.get(tokens, id) |> option.from_result })
  use model <- result.try(case option.then(used, fn(used) { used.model }) {
    Some(model) -> Ok(Some(model))
    None -> sessions.session_model(db, session) |> result.map_error(shared.Turn)
  })
  let #(state, answered, failure) = case turn {
    None -> #("not_started", None, None)
    Some(turn) -> outcome(turn.state, text)
  }
  // A finished attempt shows its answer instead.
  use progress <- result.try(case id, text && state != "done" {
    Some(id), True -> stored(executor_context.partial(db, id))
    Some(_), False | None, _ -> Ok(None)
  })
  use made <- result.map(case id {
    None -> Ok([])
    Some(id) ->
      files.list(db, session)
      |> result.map(list.filter(_, fn(file) { file.turn_id == Some(id) }))
      |> result.replace_error(shared.Refused(tasks.TryAgain))
  })
  let count = fn(pick: fn(turn_costs.Tokens) -> Option(Int)) {
    json.nullable(option.then(used, pick), json.int)
  }
  let seconds =
    list.first(times) |> result.map(fn(time) { time.1 }) |> option.from_result
  let cost = option.map(used, fn(used) { used.cost_micro })
  let instructions = case instructions {
    "" -> None
    _ -> Some(instructions)
  }
  json.object([
    #("conversation", json.string(name)),
    #("turn_id", json.nullable(id, json.string)),
    #("state", json.string(state)),
    #("live_turn_id", json.nullable(live, json.string)),
    #("followup", json.nullable(option.map(followup, phase), json.string)),
    #("waits_on", json.nullable(waits, json.string)),
    #("tool", json.nullable(tool, json.string)),
    #("model", json.nullable(model, json.string)),
    #("seconds", json.nullable(seconds, json.int)),
    #("input_tokens", count(fn(used) { used.input })),
    #("output_tokens", count(fn(used) { used.output })),
    #(
      "usage_incomplete",
      json.bool(
        option.map(used, fn(used) { used.incomplete }) |> option.unwrap(False),
      ),
    ),
    #("cost_micro", json.nullable(cost, json.int)),
    #("instructions", json.nullable(instructions, json.string)),
    #("progress", json.nullable(progress, json.string)),
    #("result", json.nullable(answered, json.string)),
    #("failure", json.nullable(failure, json.string)),
    #(
      "files",
      json.array(made, fn(file) {
        json.object([
          #("conversation", json.string(name)),
          ..file_api.fields(file)
        ])
      }),
    ),
  ])
}

/// The state, the answer and the failure of an attempt.
fn outcome(
  state: sessions.State,
  text: Bool,
) -> #(String, Option(String), Option(String)) {
  case state {
    sessions.Done(answer:, ..) -> {
      let answered = case text {
        True -> {
          let noted = answer_note.present(answer)
          Some(answer.personal(noted) |> result.unwrap(noted))
        }
        False -> None
      }
      #("done", answered, None)
    }
    sessions.Failed(code) -> #(
      "failed",
      None,
      Some(task_json.public_failure(code)),
    )
    sessions.Running -> #("running", None, None)
    sessions.Waiting -> #("waiting", None, None)
    sessions.Stopping -> #("stopping", None, None)
    sessions.Stopped -> #("stopped", None, None)
  }
}

fn phase(phase: session_activity.Phase) -> String {
  case phase {
    session_activity.Running -> "running"
    session_activity.Waiting -> "waiting"
    session_activity.Stopping -> "stopping"
    session_activity.Stopped -> "stopped"
    session_activity.Done -> "done"
    session_activity.Failed -> "failed"
  }
}

/// A word of a person comes before every other reason to wait.
fn waits(
  board: Board,
  latest: Option(session_activity.Turn),
  live: Option(String),
) -> Result(Option(String), Problem) {
  case live {
    None -> Ok(None)
    Some(id) -> {
      use asked <- result.try(
        stored(conversation_activity.asking(board.context, [id])),
      )
      case dict.get(asked, id), latest {
        Ok(conversation_activity.AsksApproval), _ -> Ok(Some("approval"))
        Ok(conversation_activity.AsksQuestion), _ -> Ok(Some("question"))
        Error(Nil), latest -> {
          let waiting =
            option.map(latest, fn(turn) { turn.phase })
            == Some(session_activity.Waiting)
          use <- bool.guard(!waiting, Ok(None))
          use open <- result.map(
            stored(delegation.open_deadline(board.context.database, id)),
          )
          case open {
            Some(_) -> Some("executors")
            None -> Some("other")
          }
        }
      }
    }
  }
}

fn tool(board: Board, live: Option(String)) -> Result(Option(String), Problem) {
  case live {
    None -> Ok(None)
    Some(id) ->
      history.open_tools(board.context.database, [id])
      |> result.map(fn(tools) { dict.get(tools, id) |> option.from_result })
      |> result.replace_error(shared.Refused(tasks.TryAgain))
  }
}
