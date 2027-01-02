//// Who checks the result of a card, for the page that shows it: the steps in
//// their order, their settings and what is still missing before it is done.

import gleam/bool
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/task_evidence
import hub/team_board/review_notice
import hub/team_board/review_policy.{type Policy}
import hub/team_board/review_work as work
import hub/team_board/shared.{type Board}
import task_assignments.{type Review}
import task_goals
import tasks

/// Null for a card that is not for the agent: nobody checks what a person did.
pub fn shown(
  board: Board,
  task: tasks.Task,
  plan: task_goals.Plan,
  cycles: List(task_goals.Cycle),
  review: Option(Review),
) -> Json {
  use <- bool.guard(task.assignee != Some(shared.agent), json.null())
  let evidence = shared.requires_evidence(board, task)
  let policy =
    option.then(review, fn(review) {
      review_policy.read(task.body, review) |> option.from_result
    })
  let automatic = case plan.goal {
    Some(_) -> ["automatic"]
    None -> []
  }
  let person_checks =
    task.acceptance == task_assignments.needs_review && !task.agent_review
  let handoff = case review, person_checks {
    Some(task_assignments.Review(stopped: Some(reason), ..)), True ->
      Some(reason)
    None, True -> unchecked(task, cycles)
    Some(task_assignments.Review(..)), _ | None, False -> None
  }
  let agents = case handoff, policy {
    None, Some(policy) -> list.map(work.gates(policy.work), gate)
    Some(_), _ | None, None -> []
  }
  let person = case person_checks {
    True -> ["person"]
    False -> []
  }
  let by = list.flatten([automatic, agents, person])
  let missing = case task.status {
    tasks.Done | tasks.Cancelled -> []
    // The result is there and passed what the hub checks itself.
    tasks.Review -> list.append(waiting(agents, review), person)
    tasks.Todo | tasks.Ready | tasks.Running | tasks.Blocked ->
      list.flatten([["result"], delivery(evidence, policy, review), by])
  }
  let criteria = case evidence {
    True -> task_evidence.criteria_for(task.body, task.agent_review)
    False -> None
  }
  let notice = case handoff {
    Some(reason) -> [#("handoff", review_notice.encode(reason))]
    None -> []
  }
  json.object([
    #("by", json.array(by, json.string)),
    #("missing", json.array(missing, json.string)),
    #("evidence", json.bool(evidence)),
    #("criteria", json.string(option.unwrap(criteria, task.body))),
    #("policy", json.nullable(policy, policy_json)),
    ..notice
  ])
}

/// Why the automatic check left this result to a person, if it did.
fn unchecked(
  task: tasks.Task,
  cycles: List(task_goals.Cycle),
) -> Option(String) {
  use <- bool.guard(task.status != tasks.Review, None)
  use cycle <- option.then(list.last(cycles) |> option.from_result)
  use judged <- option.then(cycle.judged)
  case
    judged.verdict == task_goals.JudgeFailed
    && review_notice.unjudged(judged.gaps)
  {
    True -> Some(judged.gaps)
    False -> None
  }
}

fn gate(gate: work.Gate) -> String {
  case gate {
    work.Verify(_) -> "verifier"
    work.Review(_) -> "reviewer"
  }
}

/// The reviewer of a change is opened only after the verifier has approved.
fn waiting(agents: List(String), review: Option(Review)) -> List(String) {
  let opened = case review {
    Some(review) -> review.opening != None
    None -> False
  }
  case agents, opened {
    ["verifier", "reviewer"], True -> ["reviewer"]
    _, _ -> agents
  }
}

fn delivery(
  evidence: Bool,
  policy: Option(Policy),
  review: Option(Review),
) -> List(String) {
  let when = fn(needed, word) {
    case needed {
      True -> [word]
      False -> []
    }
  }
  let artifact = option.then(policy, fn(policy) { policy.artifact })
  let change = option.then(review, fn(review) { review.change })
  list.flatten([
    when(evidence, "evidence"),
    when(artifact != None, "artifact"),
    when(change != None, "change"),
  ])
}

fn policy_json(policy: Policy) -> Json {
  let #(verifier, reviewer) = case policy.work {
    work.Legacy(reviewer:) -> #(None, Some(reviewer))
    work.ResultCheck(verifier:) -> #(Some(verifier), None)
    work.Change(verifier:, reviewer:, ..) -> #(Some(verifier), Some(reviewer))
  }
  let change =
    work.pin(policy.work) |> option.map(string.replace(_, "Change: ", ""))
  json.object([
    #("verifier", json.nullable(verifier, json.string)),
    #("reviewer", json.nullable(reviewer, json.string)),
    #("checks", json.array(policy.checks, json.string)),
    #("max_attempts", json.int(policy.max_attempts)),
    #("deadline", json.int(policy.deadline)),
    #("budget_micro", json.int(policy.budget)),
    #("artifact", json.nullable(policy.artifact, json.string)),
    #("change", json.nullable(change, json.string)),
  ])
}
