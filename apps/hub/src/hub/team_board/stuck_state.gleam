//// What a personal card is stuck on or waits for now.

import gleam/bool
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/task_delivery
import hub/team_board/shared
import person_autonomy.{type Aspect}
import pog
import questions
import task_assignments
import task_comments.{type Comment}
import task_threads
import tasks

pub type Stuck {
  Stuck(
    aspect: Aspect,
    claim_no: Int,
    /// The question on the card, empty for a block.
    comment_id: String,
    /// The note of the block or the words of the question.
    reason: String,
    /// The same for the same reason, result and words of the person.
    digest: String,
    result: String,
    comments: List(Comment),
    /// Only the person lets it go on: they stopped or quarantined it, a
    /// restore lost what it did, or its result is theirs to accept.
    kept_by_person: Bool,
  )
}

/// None for a card that does not wait for anybody.
pub fn of(
  db: pog.Connection,
  board: String,
  task: tasks.Task,
) -> Result(Option(Stuck), tasks.Refusal) {
  use <- bool.lazy_guard(task.assignee == Some(draft), fn() {
    idea(db, board, task)
  })
  use <- bool.guard(task.assignee != Some(shared.agent), Ok(None))
  case task.status, task.block {
    tasks.Blocked, Some(block) -> {
      let kept = case block.code {
        // After a restore nothing tells what the card did since.
        Some("run_stopped")
        | Some("part_stopped")
        | Some("agent_quarantined")
        | Some("restored") -> True
        Some(_) | None -> False
      }
      found(db, board, task, person_autonomy.Stuck, "", block.note, kept)
      |> result.map(Some)
    }
    tasks.Running, _ -> {
      use current <- result.try(task_threads.current(db, board, task.task_id))
      case current {
        None -> Ok(None)
        Some(run) -> asked(db, board, task, run.turn_id)
      }
    }
    // An independent review decides about its own cards.
    tasks.Review, _ ->
      case
        task.acceptance == task_assignments.needs_review && !task.agent_review
      {
        True -> {
          // A person chose to accept it, or a limit left it to one.
          use kept <- result.try(task_assignments.person_checks(
            db,
            board,
            task.task_id,
          ))
          found(db, board, task, person_autonomy.Review, "", "", kept)
          |> result.map(Some)
        }
        False -> Ok(None)
      }
    tasks.Blocked, None
    | tasks.Todo, _
    | tasks.Ready, _
    | tasks.Done, _
    | tasks.Cancelled, _
    -> Ok(None)
  }
}

/// The assignee of a rough idea in triage.
pub const draft = "draft"

/// The agent writes the details, so they are no part of what repeats.
fn idea(
  db: pog.Connection,
  board: String,
  task: tasks.Task,
) -> Result(Option(Stuck), tasks.Refusal) {
  case task.status {
    tasks.Todo | tasks.Ready ->
      found(db, board, task, person_autonomy.Idea, "", "", False)
      |> result.map(fn(found) {
        Some(Stuck(..found, reason: task.title <> "\n" <> task.body))
      })
    tasks.Running
    | tasks.Blocked
    | tasks.Review
    | tasks.Done
    | tasks.Cancelled -> Ok(None)
  }
}

fn asked(
  db: pog.Connection,
  board: String,
  task: tasks.Task,
  turn: String,
) -> Result(Option(Stuck), tasks.Refusal) {
  use open <- result.try(
    questions.open_of(db, [turn]) |> result.map_error(task_delivery.failed),
  )
  case dict.get(open, turn) {
    Error(Nil) -> Ok(None)
    Ok(question) -> {
      use comments <- result.try(task_comments.list(db, board, task.task_id))
      let posted =
        list.find(comments, fn(comment) {
          comment.kind == "question" && comment.question_id == Some(question.id)
        })
      case posted {
        Error(Nil) -> Ok(None)
        Ok(comment) -> {
          let kept = False
          found(
            db,
            board,
            task,
            person_autonomy.Ask,
            comment.id,
            question.text,
            kept,
          )
          |> result.map(Some)
        }
      }
    }
  }
}

fn found(
  db: pog.Connection,
  board: String,
  task: tasks.Task,
  aspect: Aspect,
  comment_id: String,
  reason: String,
  kept_by_person: Bool,
) -> Result(Stuck, tasks.Refusal) {
  use comments <- result.try(task_comments.list(db, board, task.task_id))
  use attempts <- result.map(task_assignments.attempts(
    tasks.postgres(db),
    board,
    task.task_id,
  ))
  let last =
    list.fold(attempts, "", fn(last, attempt) {
      option.unwrap(attempt.result, last)
    })
  let said =
    list.filter_map(comments, fn(comment) {
      case comment.kind {
        "person" | "answer" ->
          Ok(comment.id <> "/" <> int.to_string(comment.version))
        _ -> Error(Nil)
      }
    })
  Stuck(
    aspect:,
    claim_no: task.claim_no,
    comment_id:,
    reason:,
    digest: digest(aspect, reason, last, said),
    result: last,
    comments:,
    kept_by_person:,
  )
}

/// The same comparison is used by delivery and by the waiting offer.
pub fn digest(
  aspect: Aspect,
  reason: String,
  last: String,
  said: List(String),
) -> String {
  shared.digest([
    person_autonomy.aspect_id(aspect),
    wording(reason),
    wording(last),
    ..said
  ])
}

/// The words of a text without case and punctuation: a model that writes the
/// same reason again rarely repeats it to the letter.
pub fn wording(text: String) -> String {
  string.lowercase(text)
  |> string.to_graphemes
  |> list.map(fn(grapheme) {
    // Name what to skip: letters of many scripts have no upper case.
    let marks = " \t\n\r\r\n.,;:!?…\"'`()[]{}<>-–—*_/\\|#«»“”‘’。、，！？：；「」（）"
    case string.contains(marks, grapheme) {
      True -> " "
      False -> grapheme
    }
  })
  |> string.concat
  |> string.split(" ")
  |> list.filter(fn(word) { word != "" })
  |> string.join(" ")
}
