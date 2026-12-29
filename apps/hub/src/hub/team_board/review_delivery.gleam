//// What a personal submission must carry besides its text before a reviewer
//// sees it: the named result file and the evidence of its pinned change. The
//// answer is bound into the reviewer's revision, so an approval cannot
//// outlive either of them.

import change_github
import change_revision.{type Seen}
import files
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/team_board/review_policy.{type Policy}
import hub/team_board/shared.{type Board, type Problem}
import task_assignments.{type Review}
import task_personal
import tasks

pub type Failure {
  Feedback(String)
}

const shown_file = 8000

/// `Error` inside the answer names what the author has to add or fix.
pub fn subject(
  board: Board,
  task: tasks.Task,
  policy: Policy,
  review: Review,
  text: String,
  worker: String,
  claim_no: Int,
) -> Result(Result(String, Failure), Problem) {
  use delivered <- result.try(case policy.artifact {
    None -> Ok(Ok(""))
    Some(name) -> artifact(board, task, name, text, worker, claim_no)
  })
  use file <- try_gate(delivered)
  case review.change {
    None -> Ok(Ok(file))
    Some(#(operation, state)) ->
      Ok(
        change(task.task_id, operation, state, worker)
        |> result.map(fn(pinned) {
          case file {
            "" -> pinned
            _ -> pinned <> "\n" <> file
          }
        }),
      )
  }
}

fn try_gate(
  found: Result(String, Failure),
  next: fn(String) -> Result(Result(String, Failure), Problem),
) -> Result(Result(String, Failure), Problem) {
  case found {
    Ok(value) -> next(value)
    Error(missing) -> Ok(Error(missing))
  }
}

fn artifact(
  board: Board,
  task: tasks.Task,
  name: String,
  text: String,
  worker: String,
  claim_no: Int,
) -> Result(Result(String, Failure), Problem) {
  let missing = Ok(Error(Feedback("missing artifact: send the file " <> name)))
  let usage =
    list.any(string.split(text, "\n"), fn(line) {
      case string.trim(line) {
        "Usage:" <> how -> string.trim(how) != ""
        _ -> False
      }
    })
  use <- bool.guard(
    !usage,
    Ok(
      Error(Feedback(
        "missing usage instructions: add a line starting with Usage:",
      )),
    ),
  )
  use bound <- result.try(
    task_personal.opening(
      board.context.database,
      shared.id(board),
      task.task_id,
      claim_no,
    )
    |> shared.refusable,
  )
  case bound {
    task_personal.Unsent | task_personal.Erased -> missing
    task_personal.Bound(session, _) -> {
      let unread = fn(_) { shared.Refused(tasks.TryAgain) }
      use all <- result.try(
        files.list(board.context.database, session)
        |> result.map_error(unread),
      )
      let found =
        list.filter(all, fn(file) {
          file.turn_id == Some(worker) && file.name == name
        })
        |> list.last
      case found {
        Error(Nil) -> missing
        Ok(file) -> {
          use whole <- result.try(
            files.read(
              board.context.database,
              board.context.bucket,
              session,
              file.id,
            )
            |> result.map_error(unread),
          )
          case whole {
            None -> missing
            Some(whole) -> Ok(Ok(shown(name, whole.content)))
          }
        }
      }
    }
  }
}

fn shown(name: String, content: BitArray) -> String {
  let digest =
    crypto.hash(crypto.Sha256, content)
    |> bit_array.base16_encode
    |> string.lowercase
  let head = "Artifact: " <> name <> " sha256 " <> digest
  case bit_array.to_string(content) {
    Error(Nil) -> head <> " (binary)"
    Ok(text) ->
      head
      <> "\n"
      <> {
        string.to_utf_codepoints(text)
        |> list.take(shown_file)
        |> string.from_utf_codepoints
      }
  }
}

/// Only an observation that this attempt's own turn completed counts, so a
/// new head is checked again before anybody approves it.
fn change(
  task: String,
  operation: String,
  state: String,
  worker: String,
) -> Result(String, Failure) {
  use <- bool.guard(
    operation == "",
    Error(Feedback(
      "no pull request yet: publish your commits on the task branch and call task_change",
    )),
  )
  use pin <- result.try(
    change_github.pin(task, operation)
    |> result.replace_error(Feedback("the pinned change cannot be read")),
  )
  let stale =
    Feedback(
      "no change evidence from this attempt: call task_change until no check is pending",
    )
  use seen <- result.try(change_revision.seen(state) |> option.to_result(stale))
  use <- bool.guard(seen.turn != worker, Error(stale))
  let where = change_github.link(pin, seen.number) <> " at head " <> seen.head
  case blockers(seen) {
    [] -> Ok("Change: " <> where <> " revision " <> seen.key)
    found -> Error(Feedback(string.join(found, "\n") <> "\non " <> where))
  }
}

fn blockers(seen: Seen) -> List(String) {
  let checks =
    list.filter_map(seen.evidence.checks, fn(check) {
      let workflow = "workflow " <> int.to_string(check.workflow)
      case check.outcome {
        "success" -> Error(Nil)
        "failure" ->
          Ok(
            "failed check: " <> workflow <> ", run " <> int.to_string(check.run),
          )
        _ -> Ok("check not finished: " <> workflow)
      }
    })
  let changes =
    list.filter_map(seen.evidence.feedback, fn(review) {
      case review.state {
        "CHANGES_REQUESTED" ->
          Ok(
            "changes requested in review "
            <> int.to_string(review.review)
            <> " (read it on the pull request)",
          )
        _ -> Error(Nil)
      }
    })
  list.append(checks, changes)
}
