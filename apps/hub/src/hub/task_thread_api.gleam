//// A person acts on their own board or on a team they still belong to.
//// No request field names a board, a person or an agent.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/result
import gleam/set
import hub/access
import hub/context.{type Context}
import hub/reply
import hub/task_answer
import hub/task_delivery
import hub/task_evidence as evidence
import hub/task_question
import hub/team_board/shared
import hub/turn_access
import people.{type Person}
import task_assignments
import task_comments
import tasks
import wisp.{type Request, type Response}

pub fn on_board(
  context: Context,
  person: Person,
  values: List(String),
  perform: fn(String, String) -> Response,
) -> Response {
  case values {
    [task] -> perform("person/" <> person.id, task)
    [team, task] -> {
      use <- access.require_member(context, person, team)
      perform("team/" <> team, task)
    }
    _ -> wisp.not_found()
  }
}

pub fn read(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use board, task <- on_board(context, person, values)
  case comments(context, board, task, person.id) {
    Ok(#(thread, _)) -> reply.ok([#("comments", thread)], 200)
    Error(reason) -> task_answer.refused(reason)
  }
}

/// Return the count of this snapshot: another post could have arrived since
/// the board read the task. Only a receipt for this exact edit counts.
pub fn comments(
  context: Context,
  board: String,
  task: String,
  person: String,
) -> Result(#(Json, Int), tasks.Refusal) {
  use found <- result.try(task_comments.list(context.database, board, task))
  use consumed <- result.try(
    case list.any(found, fn(c) { c.kind == "person" }) {
      True -> task_delivery.read(context.database, task)
      False -> Ok([])
    },
  )
  use open <- result.try(case list.any(found, fn(c) { c.kind == "question" }) {
    True -> task_question.answerable(context, board, task, person, found)
    False -> Ok([])
  })
  let read = set.from_list(consumed)
  let thread =
    json.array(found, fn(c) {
      json.object([
        #("id", json.string(c.id)),
        #("author", json.string(c.author)),
        #("kind", json.string(c.kind)),
        #("text", json.string(c.text)),
        #("created_at", json.string(c.created_at)),
        #("edited", json.bool(c.edited)),
        #("read", json.bool(set.contains(read, #(c.id, c.version)))),
        #("can_edit", json.bool(c.kind == "person" && c.author == person)),
        #("can_answer", json.bool(list.contains(open, c.id))),
      ])
    })
  Ok(#(thread, list.length(found)))
}

fn mutation(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
  apply: fn(String, String, String, Dict(String, String)) -> Response,
) -> Response {
  use board, task <- on_board(context, person, values)
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  case decode.run(body, decode.dict(decode.string, decode.string)) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(fields) ->
      apply(board, task, shared.digest([board, task, person.id, key]), fields)
  }
}

pub fn change(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use board, task, key, fields <- mutation(request, context, person, values)
  let write = fn(action, id, text) {
    task_delivery.change(context, board, task, person.id, key, action, id, text)
    |> changed
  }
  let count = dict.size(fields)
  case
    dict.get(fields, "action"),
    dict.get(fields, "id"),
    dict.get(fields, "text")
  {
    Ok("add"), Error(Nil), Ok(text) if count == 2 ->
      write("add", "comment-" <> key, text)
    Ok("edit"), Ok(id), Ok(text) if count == 3 -> write("edit", id, text)
    Ok("delete"), Ok(id), Error(Nil) if count == 2 -> write("delete", id, "")
    Ok("answer"), Ok(id), Ok(text) if count == 3 ->
      task_question.answer(context, board, task, person.id, id, text)
    _, _, _ -> reply.problem("invalid_body", 422)
  }
}

pub fn edit(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use board, task, key, fields <- mutation(request, context, person, values)
  case dict.get(fields, "title"), dict.get(fields, "body"), dict.size(fields) {
    Ok(title), Ok(body), 2 ->
      task_comments.edit(
        context.database,
        board,
        task,
        person.id,
        key,
        title,
        body,
        fn(old, review, has_goal, agent_review) {
          case board {
            // A review policy is fixed at creation: only the title may change.
            "person/" <> _ ->
              case agent_review {
                True if old != body -> Error(tasks.Invalid("evidence_review"))
                True -> Ok(Nil)
                False ->
                  case evidence.required(body) {
                    True -> Error(tasks.Invalid("evidence_review"))
                    False -> Ok(Nil)
                  }
              }
            _ -> check_evidence(body, old, review, has_goal, agent_review)
          }
        },
      )
      |> changed
    _, _, _ -> reply.problem("invalid_body", 422)
  }
}

fn check_evidence(
  body: String,
  old: String,
  review: Bool,
  has_goal: Bool,
  agent_review: Bool,
) -> Result(Nil, tasks.Refusal) {
  use <- bool.guard(
    agent_review
      && old != body
      || {
      evidence.required_for(old, agent_review)
      && !evidence.required_for(body, agent_review)
    },
    Error(tasks.Invalid("evidence_review")),
  )
  let acceptance = case review {
    True -> task_assignments.needs_review
    False -> task_assignments.no_review
  }
  use _ <- result.try(evidence.check_review_for(body, acceptance, agent_review))
  evidence.check_criteria_for(body, has_goal, agent_review)
}

fn changed(result: Result(tasks.Outcome, tasks.Refusal)) -> Response {
  case result {
    Ok(tasks.Applied) -> reply.ok([reply.replayed(reply.Applied)], 200)
    Ok(tasks.Repeated) -> reply.ok([reply.replayed(reply.Replayed)], 200)
    Error(reason) -> task_answer.refused(reason)
  }
}
