//// What the task routes answer, and why they refuse.

import gleam/dict.{type Dict}
import gleam/json
import gleam/option.{type Option}
import gleam/result
import hub/reply
import hub/task_json
import sessions
import task_assignments
import task_comments
import tasks
import wisp.{type Response}

/// Why the board did not do what was asked.
pub type Problem {
  Refused(tasks.Refusal)
  Turn(sessions.Refusal)
  WrongChat
  /// The task waits for parts that are not done.
  UnfinishedParts
  /// A start of a task that runs: it is continued without one.
  AlreadyRunning
  /// The autonomy of the person, or what only they decide, forbids it.
  AskThePerson
}

/// One task with its body, or the board, where closed tasks come without it.
pub type Answer {
  One(tasks.Task)
  Detail(
    tasks.Task,
    comments: List(task_comments.Comment),
    attempts: List(task_assignments.Attempted),
    files: Dict(Int, json.Json),
  )
  ForAgent(List(tasks.Task), models: List(String))
  /// A project as it was stored, without the bodies the agent has just sent.
  Planned(
    project: tasks.Task,
    cards: List(#(Option(String), tasks.Task)),
    held: Bool,
  )
}

/// Names the field of the request that holds the refused task id.
pub fn field(name: String) -> fn(Problem) -> Problem {
  fn(problem) {
    case problem {
      Refused(tasks.Invalid("task_id")) -> Refused(tasks.Invalid(name))
      Refused(tasks.Invalid(_))
      | Refused(tasks.UnknownTask)
      | Refused(tasks.IdReused)
      | Refused(tasks.NotAllowed)
      | Refused(tasks.Cycle)
      | Refused(tasks.StaleClaim)
      | Refused(tasks.ClaimKeyReused)
      | Refused(tasks.TryAgain)
      | Refused(tasks.Failed(_))
      | Turn(_)
      | WrongChat
      | UnfinishedParts
      | AlreadyRunning
      | AskThePerson -> problem
    }
  }
}

/// A refusal of the module as a problem of the route.
pub fn refusable(result: Result(a, tasks.Refusal)) -> Result(a, Problem) {
  result.map_error(result, Refused)
}

/// A lost answer of the database is a 503: the same call may be sent again.
pub fn respond(answer: Result(Answer, Problem)) -> Response {
  case answer {
    Ok(One(task)) ->
      reply.ok([#("task", task_json.view(task, task_json.WithBody))], 200)
    Ok(Detail(task, comments, attempts, files)) ->
      reply.ok(
        [
          #("task", task_json.view(task, task_json.WithBody)),
          #("comments", json.array(comments, task_json.comment)),
          #("attempts", json.array(attempts, task_json.attempt(_, files))),
        ],
        200,
      )
    Ok(ForAgent(found, models)) ->
      reply.ok(
        [
          #("models", json.array(models, json.string)),
          #("tasks", json.array(found, task_json.listed)),
        ],
        200,
      )
    Ok(Planned(project, cards, held)) ->
      reply.ok([#("planned", planned(project, cards, held))], 200)
    Error(Turn(reason)) -> reply.refuse(reason)
    Error(WrongChat) -> reply.problem("task_model_mismatch", 409)
    Error(UnfinishedParts) -> reply.problem("unfinished_parts", 409)
    Error(AlreadyRunning) -> reply.problem("already_running", 409)
    Error(AskThePerson) -> reply.problem("ask_the_person", 409)
    Error(Refused(refusal)) -> refused(refusal)
  }
}

fn planned(
  project: tasks.Task,
  cards: List(#(Option(String), tasks.Task)),
  held: Bool,
) -> json.Json {
  let card = fn(pair: #(Option(String), tasks.Task)) {
    json.object([
      #("ref", json.nullable(pair.0, json.string)),
      #("id", json.string({ pair.1 }.task_id)),
      #("title", json.string({ pair.1 }.title)),
    ])
  }
  json.object([
    #("project", json.string(project.task_id)),
    #("held", json.bool(held)),
    #("cards", json.array(cards, card)),
  ])
}

/// The same answers for the board of a team.
pub fn refused(refusal: tasks.Refusal) -> Response {
  case refusal {
    tasks.Invalid(field:) -> reply.problem("invalid_" <> field, 422)
    tasks.UnknownTask -> reply.problem("unknown_task", 404)
    tasks.IdReused | tasks.ClaimKeyReused ->
      reply.problem("idempotency_key_reused", 409)
    tasks.NotAllowed -> reply.problem("not_allowed", 409)
    tasks.Cycle -> reply.problem("cycle", 409)
    tasks.StaleClaim -> reply.problem("stale_claim", 409)
    tasks.TryAgain -> reply.problem("try_again", 503)
    tasks.Failed(detail:) -> reply.defect("tasks: " <> detail)
  }
}
