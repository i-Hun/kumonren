//// Only a card creator at full autonomy can opt in. The
//// policy is immutable; neither an answer nor an edit chooses the reviewer.

import change_github
import change_standing.{type Standing}
import files
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/autonomy
import hub/card_model
import hub/context.{type Context}
import hub/task_evidence as evidence
import hub/team_board/review_work as work
import hub/team_board/shared.{type Board, type Problem}
import hub/trigger_loop
import hub/written_agent
import task_assignments.{type Attempted, type Review}
import tasks

pub type Policy {
  Policy(
    work: work.Work,
    checks: List(String),
    max_attempts: Int,
    deadline: Int,
    budget: Int,
    criteria: String,
    /// A result file that a personal card must deliver.
    artifact: Option(String),
    /// A personal card's own pull request, chosen by its creator. Only read at
    /// creation: afterwards the card's row says it.
    change: Option(Standing),
  )
}

/// What a new card keeps beside its body.
pub type Reviewed {
  Reviewed(class: String, standing: Option(String))
}

pub fn create(
  board: Board,
  person: String,
  task_id: String,
  reviewed: Option(Reviewed),
  create: fn(tasks.Store) -> Result(tasks.Outcome, tasks.Refusal),
) -> Result(tasks.Outcome, Problem) {
  case reviewed {
    Some(Reviewed(class, standing)) ->
      task_assignments.with_review(
        board.context.database,
        person,
        shared.id(board),
        task_id,
        class,
        standing,
        create,
      )
    None -> create(board.store)
  }
  |> shared.refusable
}

pub fn validate(
  board: Board,
  person: String,
  assignee: Option(String),
  body: String,
  acceptance: task_assignments.Acceptance,
) -> Result(Option(Reviewed), Problem) {
  use _ <- result.try(
    evidence.check_review(body, acceptance) |> shared.refusable,
  )
  use <- bool.guard(!evidence.automatic(body), Ok(None))
  use <- bool.guard(
    autonomy.needs_acceptance(board.context.autonomy)
      || assignee != Some(shared.agent),
    Error(shared.Refused(tasks.Invalid("agent_review"))),
  )
  use policy <- result.try(parse(body, False))
  use <- bool.guard(
    policy.deadline <= board.context.clock.now(),
    Error(shared.Refused(tasks.Invalid("agent_review"))),
  )
  // A personal card pins its change with the operator, and only a personal
  // attempt keeps result files.
  use <- bool.guard(
    case board.owner {
      Some(owner) -> owner != person || work.class(policy.work) != "legacy"
      None -> policy.artifact != None || policy.change != None
    },
    Error(shared.Refused(tasks.Invalid("agent_review"))),
  )
  use _ <- result.map(
    list.try_each(work.gates(policy.work), fn(gate) {
      written_agent.may_choose(
        board.context,
        person,
        shared.team_of(board),
        gate.agent,
      )
      |> result.replace(Nil)
      |> result.map_error(fn(error) {
        case error {
          written_agent.NotThere -> shared.Refused(tasks.Invalid("reviewer"))
          written_agent.Unknown -> shared.Refused(tasks.TryAgain)
        }
      })
    }),
  )
  Some(Reviewed(
    work.class(policy.work),
    option.map(policy.change, change_standing.text),
  ))
}

pub fn read(body: String, review: Review) -> Result(Policy, Problem) {
  use policy <- result.try(parse(body, review.class == "legacy"))
  use <- bool.guard(
    work.class(policy.work) != review.class,
    Error(shared.Refused(tasks.Invalid("agent_review"))),
  )
  Ok(policy)
}

pub fn instruction(board: Board, task: tasks.Task) -> Result(String, Problem) {
  use <- bool.guard(!task.agent_review, Ok(""))
  use review <- result.try(state(board, task))
  use policy <- result.try(read(task.body, review))
  let delivery = case policy.artifact {
    None -> ""
    Some(name) ->
      "\nSend the runnable result with the file tool under the exact name "
      <> name
      <> " and explain how to run it in a line that starts with Usage:."
  }
  use change <- result.map(case review.change, review.standing {
    None, _ -> Ok("")
    Some(_), None ->
      Ok(
        "\nThis card has a pinned change. Before you finish, call task_change until no check is pending.",
      )
    Some(_), Some(text) ->
      change_standing.read(text)
      |> result.map(publishing(_, task.task_id))
      |> result.replace_error(shared.Refused(tasks.Invalid("agent_review")))
  })
  delivery
  <> change
  <> case work.pin(policy.work) {
    None -> ""
    Some(pin) ->
      "\nWork only on this pinned change. Include this exact line once in addition to your evidence:\n"
      <> pin
  }
}

fn publishing(standing: Standing, task: String) -> String {
  "\nThis card opens its own pull request in "
  <> standing.owner
  <> "/"
  <> standing.repo
  <> " against "
  <> standing.base
  <> ". Publish your commits to the branch "
  <> change_github.branch_prefix
  <> change_github.task_key(task)
  <> " of that repository with the GitHub tools, then call task_change, which opens it; never open a pull request yourself. Later attempts push to the same branch. While task_change shows a check as pending, run `sleep 240` in the shell and call task_change again: do not finish before the checks do."
}

fn parse(body: String, legacy: Bool) -> Result(Policy, Problem) {
  let invalid = shared.Refused(tasks.Invalid("agent_review"))
  use #(_, rest) <- result.try(
    string.split_once(body, "\n") |> result.replace_error(invalid),
  )
  use #(line, criteria) <- result.try(
    string.split_once(rest, "\n") |> result.replace_error(invalid),
  )
  let decoder = {
    use checks <- decode.field("checks", decode.list(decode.string))
    use work <- decode.then(work.decoder(legacy, line, list.length(checks)))
    use attempts <- decode.field("max_attempts", decode.int)
    use deadline <- decode.field("deadline", decode.int)
    use budget <- decode.field("budget_micro", decode.int)
    use artifact <- decode.optional_field(
      "artifact",
      None,
      decode.map(decode.string, Some),
    )
    // Stored single-review cards may hold a field of this name that means
    // nothing.
    use change <- decode.then(case legacy {
      True -> decode.success(None)
      False ->
        decode.optionally_at(
          ["change"],
          None,
          decode.map(change_standing.decoder(), Some),
        )
    })
    decode.success(Policy(
      work,
      checks,
      attempts,
      deadline,
      budget,
      criteria,
      artifact,
      change,
    ))
  }
  use policy <- result.try(
    json.parse(line, decoder) |> result.replace_error(invalid),
  )
  let checks = policy.checks
  let malformed =
    list.any(checks, fn(name) {
      name == ""
      || string.trim(name) != name
      || string.length(name) > 100
      || string.contains(name, "\n")
      || string.contains(name, "\r")
      || string.contains(name, "\u{0000}")
    })
  use <- bool.guard(
    checks == []
      || list.length(checks) > 32
      || malformed
      || list.unique(checks) != checks
      || policy.max_attempts < 1
      || policy.max_attempts > 100
      || policy.deadline < 1
      || policy.budget < 1
      || string.trim(criteria) == ""
      || case policy.artifact {
      Some(name) -> !files.exact_name(name) || string.length(name) > 200
      None -> False
    },
    Error(invalid),
  )
  Ok(policy)
}

pub fn state(board: Board, task: tasks.Task) -> Result(Review, Problem) {
  task_assignments.review(board.context.database, shared.id(board), task)
  |> shared.refusable
}

/// The review that a card shows: its own, or a stopped one after which a person
/// took the card over.
pub fn shown(
  board: Board,
  task: tasks.Task,
) -> Result(Option(Review), Problem) {
  case state(board, task) {
    Ok(review) ->
      case task.agent_review || review.stopped != None {
        True -> Ok(Some(review))
        False -> Ok(None)
      }
    Error(problem) ->
      case !task.agent_review && problem == shared.Refused(tasks.StaleClaim) {
        True -> Ok(None)
        False -> Error(problem)
      }
  }
}

pub fn cost(context: Context, review: Review) -> Result(Int, Problem) {
  use costs <- result.map(
    context.turn_costs(review.turns)
    |> result.replace_error(shared.Refused(tasks.TryAgain)),
  )
  use sum, #(_, cost) <- list.fold(costs, review.judges)
  sum + cost.settled_micro + cost.held_micro
}

pub fn limit(
  context: Context,
  policy: Policy,
  review: Review,
) -> Result(Option(String), Problem) {
  use <- bool.guard(review.stopped != None, Ok(review.stopped))
  use <- bool.guard(
    context.clock.now() >= policy.deadline,
    Ok(Some("review: deadline reached")),
  )
  use spent <- result.map(cost(context, review))
  case spent >= policy.budget {
    True -> Some("review: budget exhausted")
    False -> None
  }
}

/// Unlike a policy stop, this pause ends when a member confirms a new
/// choice or the confirmed model is offered again.
pub fn retry_note(
  context: Context,
  task: tasks.Task,
  last: Attempted,
) -> Option(String) {
  use <- bool.guard(
    task.status != tasks.Ready || last.answer != Some(task_assignments.SentBack),
    None,
  )
  case card_model.require(context, task.model) {
    Error(_) -> Some(card_model.note(task.model))
    Ok(_) if task.model != last.model ->
      Some("review: confirm the changed model before starting again")
    Ok(_) -> None
  }
}

/// A lease recovery keeps the same conversation and is not another try.
pub fn retry_limit(
  policy: Policy,
  attempts: List(Attempted),
) -> Option(String) {
  let started =
    list.count(attempts, fn(attempt) {
      case shared.worker(attempt) {
        shared.Agent(origin:, ..) -> origin == attempt.claim_no
        shared.Person(..) -> False
      }
    })
  use <- bool.guard(
    started >= policy.max_attempts,
    Some("review: attempt limit reached"),
  )
  let returned =
    list.filter(attempts, fn(attempt) {
      attempt.answer == Some(task_assignments.SentBack)
    })
  case list.reverse(returned) {
    [last, before, ..]
      if last.result == before.result || last.note == before.note
    -> Some("review: repeated failure")
    _ -> None
  }
}

/// Manual and scheduled starts must not get around the limits either.
pub fn may_start(
  board: Board,
  task: tasks.Task,
  attempts: List(Attempted),
) -> Result(Nil, Problem) {
  use <- bool.guard(!task.agent_review, Ok(Nil))
  use review <- result.try(state(board, task))
  use policy <- result.try(read(task.body, review))
  use limit <- result.try(limit(board.context, policy, review))
  case limit, retry_limit(policy, attempts) {
    None, None -> Ok(Nil)
    _, _ -> Error(shared.Refused(tasks.NotAllowed))
  }
}

/// A recovered claim is not another attempt, but it is still paid work.
pub fn running_limit(
  board: Board,
  task: tasks.Task,
) -> Result(Option(String), Problem) {
  use <- bool.guard(!task.agent_review, Ok(None))
  use review <- result.try(state(board, task))
  use config <- result.try(read(task.body, review))
  use reason <- result.try(limit(board.context, config, review))
  use <- bool.guard(reason != None, Ok(reason))
  case board.owner {
    None -> Ok(None)
    Some(owner) ->
      case trigger_loop.may_start(board.context, owner) {
        Ok(Nil) -> Ok(None)
        Error(trigger_loop.Later) -> Error(shared.Refused(tasks.TryAgain))
        Error(trigger_loop.Never(_)) | Error(trigger_loop.Paused(_)) ->
          Ok(Some("review: starter no longer authorized"))
      }
  }
}
