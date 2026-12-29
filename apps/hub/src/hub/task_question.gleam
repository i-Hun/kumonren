//// A member sees a task question, but only the starter of the exact turn
//// can continue it. Only an answer given on the board is public.

import gleam/bool
import gleam/dict
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/question_api
import hub/reply
import hub/task_answer
import hub/task_delivery
import hub/team_board/shared
import pog
import questions
import session_activity
import storage
import task_comments.{type Comment}
import task_threads.{type Run}
import tasks
import wisp.{type Response}

type Posted {
  Posted(id: String, question: String, turn: String)
}

fn posted(comment: Comment) -> Result(Posted, questions.Refusal) {
  case comment.kind, comment.question_id, comment.turn_id {
    "question", Some(question), Some(turn) ->
      Ok(Posted(comment.id, question, turn))
    _, _, _ -> Error(questions.UnknownQuestion)
  }
}

fn binding(
  db: pog.Connection,
  board: String,
  task: String,
  person: String,
  turn: String,
) -> Result(Option(Run), tasks.Refusal) {
  use runs <- result.map(task_threads.active(db, turn))
  list.find(runs, fn(run) {
    run.board == board && run.task == task && run.starter == person
  })
  |> option.from_result
}

/// Never look up arbitrary questions sent by a client. The ids on the wire
/// are comment ids, not ids of a private session's questions.
pub fn answerable(
  context: Context,
  board: String,
  task: String,
  person: String,
  comments: List(Comment),
) -> Result(List(String), tasks.Refusal) {
  let candidates = list.filter_map(comments, posted)
  use <- bool.guard(candidates == [], Ok([]))
  let db = context.database
  let turns = list.map(candidates, fn(item) { item.turn }) |> list.unique
  use open <- result.try(
    questions.open_of(db, turns) |> result.map_error(task_delivery.failed),
  )
  let pending =
    list.filter(candidates, fn(item) {
      case dict.get(open, item.turn) {
        Ok(question) -> item.question == question.id
        Error(Nil) -> False
      }
    })
  use found <- result.map(
    list.try_map(pending, fn(item) {
      use current <- result.try(binding(db, board, task, person, item.turn))
      case current {
        None -> Ok(None)
        Some(run) -> {
          use activity <- result.map(
            session_activity.read(db, [run.session_id])
            |> result.map_error(task_delivery.failed),
          )
          case activity {
            [session]
              if session.turn.turn_id == run.turn_id
              && {
                session.turn.phase == session_activity.Running
                || session.turn.phase == session_activity.Waiting
              }
            -> Some(item.id)
            _ -> None
          }
        }
      }
    }),
  )
  option.values(found)
}

pub fn answer(
  context: Context,
  board: String,
  task: String,
  person: String,
  id: String,
  text: String,
) -> Response {
  let outcome = {
    use tx <- storage.transaction(context.database, question_api.failed)
    use comments <- result.try(
      task_comments.list(tx, board, task)
      |> result.map_error(task_answer.refused),
    )
    use question <- result.try(
      list.find(comments, fn(comment) { comment.id == id })
      |> result.replace_error(questions.UnknownQuestion)
      |> result.try(posted)
      |> result.map_error(fn(refusal) {
        question_api.refused(question_api.Question(refusal))
      }),
    )
    let repeated = fn(rows: List(Comment)) {
      list.any(rows, fn(row) {
        row.kind == "answer"
        && row.question_id == Some(question.question)
        && row.author == person
        && row.text == text
      })
    }
    // A retry after the task has finished cannot wake a later wait.
    use <- bool.guard(repeated(comments), Ok(True))
    use current <- result.try(
      binding(tx, board, task, person, question.turn)
      |> result.map_error(task_answer.refused),
    )
    use run <- result.try(case current {
      Some(run) -> Ok(run)
      None -> Error(reply.problem("unknown_question", 404))
    })
    let to =
      question_api.Target(
        person,
        run.session_id,
        run.turn_id,
        question.question,
      )
    use replay <- result.try(
      question_api.settle_in(tx, to, text)
      |> result.map_error(question_api.refused),
    )
    case replay {
      True -> {
        // A concurrent board answer may have committed while we waited for
        // the turn. Never publish or confirm an answer given privately.
        use latest <- result.try(
          task_comments.list(tx, board, task)
          |> result.map_error(task_answer.refused),
        )
        case repeated(latest) {
          True -> Ok(True)
          False -> Error(reply.problem("question_closed", 409))
        }
      }
      False ->
        task_comments.post(
          tx,
          board,
          task,
          run.claim_no,
          run.turn_id,
          "answer-" <> shared.digest([task, question.question]),
          "answer",
          person,
          text,
          Some(question.question),
        )
        |> result.map_error(task_answer.refused)
        |> result.replace(False)
    }
  }
  case outcome {
    Ok(replayed) -> reply.ok([#("replayed", json.bool(replayed))], 200)
    Error(response) -> response
  }
}
