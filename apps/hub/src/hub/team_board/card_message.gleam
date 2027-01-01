//// The opening is card work, not a continuation of the creating chat.

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import history
import hub/previous_result
import hub/task_evidence as evidence
import hub/team_board/review_policy
import hub/team_board/shared.{type Board, type Problem}
import task_assignments
import task_comments
import task_goals
import tasks

const message_limit = 32_000

const body_limit = 21_000

pub fn build(
  board: Board,
  task: tasks.Task,
  plan: task_goals.Plan,
  revision: Int,
  attempts: List(task_assignments.Attempted),
) -> Result(String, Problem) {
  case board.owner {
    None -> {
      use instruction <- result.map(review_policy.instruction(board, task))
      message(task, plan, revision, attempts, instruction)
    }
    Some(_) -> personal(board, task, plan, revision, attempts)
  }
}

fn personal(
  board: Board,
  task: tasks.Task,
  plan: task_goals.Plan,
  revision: Int,
  attempts: List(task_assignments.Attempted),
) -> Result(String, Problem) {
  use instruction <- result.try(review_policy.instruction(board, task))
  let body = case task.agent_review {
    False -> task.body
    True ->
      evidence.for_card_for(task.body, True)
      <> instruction
      <> "\n\n"
      <> option.unwrap(evidence.criteria_for(task.body, True), task.body)
  }
  let id = task.task_id
  let guide =
    "Work on personal card "
    <> id
    <> ". Report progress with task_comment using that task id. Ask the person with ask. Send result files with the file tool. Finish with a summary.\n\n"
    <> case task.parents {
      [] -> ""
      [_, ..] ->
        "Results of prerequisites may be shortened or left out below: read_prerequisite lists them and reads each in full.\n\n"
    }
  let previous =
    list.filter_map(attempts, fn(attempt) {
      case attempt.claim_no < revision {
        False -> Error(Nil)
        True ->
          Ok(
            "Attempt "
            <> int.to_string(attempt.claim_no)
            <> section("Feedback or reason", attempt.note)
            <> section("Result", attempt.result),
          )
      }
    })
    |> list.reverse
  use parents <- result.try(
    list.try_map(task.parents, fn(parent) {
      use runs <- result.map(shared.attempts(board, parent))
      let summary =
        list.fold(runs, None, fn(found, run) { option.or(run.result, found) })
      "Prerequisite " <> parent <> section("Result", summary)
    }),
  )
  // Human corrections arrive separately, through the versioned delivery path.
  use posts <- result.map(
    task_comments.list(board.context.database, shared.id(board), id)
    |> shared.refusable,
  )
  let discussion =
    list.filter_map(posts, fn(post) {
      case post.kind {
        "question" | "answer" | "agent" -> Ok(post.kind <> ": " <> post.text)
        _ -> Error(Nil)
      }
    })
    |> list.reverse
  let context = case previous, parents, discussion {
    [], [], [] -> ""
    _, _, _ ->
      "\n\nEarlier work. "
      <> history.outside_data_opening
      <> bounded(previous, 4000)
      <> bounded(parents, 4000)
      <> bounded(discussion, 3000)
  }
  clip(
    guide
      <> clip(task.title, 1000)
      <> "\n\n"
      <> clip(body, 18_000)
      <> checked_against(plan)
      <> context,
    message_limit,
  )
}

fn bounded(items: List(String), limit: Int) -> String {
  let size = int.max(128, limit / int.max(1, list.length(items)))
  let left = list.length(items) - limit / size
  let shown =
    list.take(items, limit / size)
    |> list.map(fn(text) { "\n\n" <> clip(text, size) })
    |> string.concat
  case left > 0 {
    True ->
      shown <> "\n\n" <> int.to_string(left) <> " more are not shown here."
    False -> shown
  }
}

/// The same for every repeat of one attempt: it reads only what was before it.
fn message(
  task: tasks.Task,
  plan: task_goals.Plan,
  revision: Int,
  attempts: List(task_assignments.Attempted),
  instruction: String,
) -> String {
  let sent_back =
    list.fold(attempts, "", fn(found, attempt) {
      case
        attempt.claim_no < revision
        && attempt.answer == Some(task_assignments.SentBack)
      {
        True ->
          case task.agent_review {
            True ->
              "\n\nYour result was sent back. (Review feedback. "
              <> history.outside_data_opening
            False -> "\n\nYour result was sent back."
          }
          <> section("Note", attempt.note)
          <> previous_result.section(attempt.result)
        False -> found
      }
    })
  let opening = case evidence.criteria_for(task.body, task.agent_review) {
    None -> task.title <> "\n\n" <> clip(task.body, body_limit)
    Some(criteria) ->
      clip(task.title, 1000)
      <> "\n\n"
      <> evidence.for_card_for(task.body, task.agent_review)
      <> instruction
      <> "\n\n"
      <> clip(criteria, body_limit)
  }
  clip(opening <> checked_against(plan) <> sent_back, message_limit)
}

fn checked_against(plan: task_goals.Plan) -> String {
  case plan.goal {
    Some(goal) ->
      "\n\nThe result is checked against this criterion:\n" <> goal.criterion
    None -> ""
  }
}

fn section(label: String, text: option.Option(String)) -> String {
  case text {
    Some(text) -> "\n\n" <> label <> ":\n" <> text
    None -> ""
  }
}

/// Code points are never fewer than the characters that a message counts.
fn clip(text: String, limit: Int) -> String {
  text
  |> string.to_utf_codepoints
  |> list.take(limit)
  |> string.from_utf_codepoints
}
