//// What the task routes answer, and why they refuse.

import gleam/json
import gleam/result
import hub/reply
import hub/task_json
import tasks
import wisp.{type Response}

pub type Problem {
  Refused(tasks.Refusal)
  /// The task waits for parts that are not done.
  UnfinishedParts
  /// A start of a task that runs: it is continued without one.
  AlreadyRunning
}

pub type Answer {
  One(tasks.Task)
  All(List(tasks.Task))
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
      | UnfinishedParts
      | AlreadyRunning -> problem
    }
  }
}

pub fn refusable(result: Result(a, tasks.Refusal)) -> Result(a, Problem) {
  result.map_error(result, Refused)
}

pub fn respond(answer: Result(Answer, Problem)) -> Response {
  case answer {
    Ok(One(task)) ->
      reply.ok([#("task", task_json.view(task, with_body: True))], 200)
    Ok(All(found)) ->
      reply.ok([#("tasks", json.array(found, task_json.listed))], 200)
    Error(UnfinishedParts) -> reply.problem("unfinished_parts", 409)
    Error(AlreadyRunning) -> reply.problem("already_running", 409)
    Error(Refused(refusal)) -> refused(refusal)
  }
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
