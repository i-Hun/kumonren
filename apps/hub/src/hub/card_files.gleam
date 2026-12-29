//// The files of a card are files of a session named after it, so they have the
//// limits of all files. A run of the card gets copies in its conversation. The
//// caller has checked who may see the board.

import audit
import files
import gleam/bool
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/file_api
import hub/person_calls
import hub/reply
import hub/task_json
import hub/tasks_request.{type Wanted}
import hub/team_board/refusal
import hub/team_board/shared.{type Board, type Problem}
import identity
import tasks
import wisp.{type Response}

/// No name of a conversation has a slash, so no conversation can take this one.
pub fn key(task_id: String) -> String {
  "card/" <> task_id
}

/// Copies the newest files into the conversation of a run and names them in its
/// opening message. The same file has the same id, so a repeat adds nothing.
pub fn for_run(
  board: Board,
  task_id: String,
  person: String,
  session_id: String,
  text: String,
) -> Result(String, Problem) {
  let database = board.context.database
  use found <- result.try(
    files.list(database, session_id: key(task_id)) |> result.map_error(problem),
  )
  let newest =
    list.drop(found, int.max(0, list.length(found) - files.message_limit))
  use copies <- result.map(
    list.try_map(newest, fn(file) {
      copy(board.context, key(task_id), file.id, session_id, person)
      |> result.map_error(problem)
    }),
  )
  case option.values(copies) {
    [] -> text
    copies -> file_api.with_files(text, copies)
  }
}

fn problem(refusal: files.Refusal) -> Problem {
  shared.Refused(case refusal {
    files.TryAgain -> tasks.TryAgain
    files.InvalidName | files.Empty | files.TooLarge | files.NoRoom ->
      tasks.Invalid("files")
    files.Failed(detail:) -> tasks.Failed(detail)
  })
}

fn copy(
  context: Context,
  from: String,
  file_id: String,
  to: String,
  person: String,
) -> Result(option.Option(files.File), files.Refusal) {
  // A copy of a card file keeps its id: removal and erasure find it by that.
  use <- bool.lazy_guard(string.starts_with(from, "card/"), fn() {
    files.copy(
      context.database,
      context.bucket,
      from:,
      file_id:,
      to:,
      person_id: person,
    )
  })
  use found <- result.try(files.read(
    context.database,
    context.bucket,
    session_id: from,
    file_id:,
  ))
  case found {
    None -> Ok(None)
    Some(file) ->
      files.attach(
        context.database,
        context.bucket,
        session_id: to,
        person_id: person,
        name: file.name,
        content: file.content,
      )
      |> result.map(Some)
  }
}

/// The actions `files`, `attach` and `download` of the agent's `tasks` tool, on
/// the board of the person of its turn.
pub fn tool(
  context: Context,
  grant: identity.Grant,
  owner: String,
  wanted: Wanted,
) -> Response {
  let board = shared.personal(context, owner, audit.Engine)
  let id = option.unwrap(wanted.task, "")
  let file = option.unwrap(wanted.file, "")
  case shared.get(board, id) {
    Error(problem) -> refusal.refused(problem)
    Ok(task) -> {
      let answer = fn(found: List(files.File)) {
        reply.ok(
          [
            #("task", task_json.view(task, task_json.WithoutBody)),
            #(
              "files",
              json.array(found, fn(file) { json.object(file_api.fields(file)) }),
            ),
          ],
          200,
        )
      }
      let copied = fn(from, to) {
        use <- bool.guard(file == "", reply.problem("invalid_file", 422))
        case copy(context, from, file, to, owner) {
          Error(refusal) -> file_api.refused(refusal)
          Ok(None) -> reply.problem("unknown_file", 404)
          Ok(Some(kept)) -> answer([kept])
        }
      }
      case wanted.action {
        // A file is content of the card too: not above its conversation.
        "attach" ->
          case
            person_calls.above(
              context,
              context.database,
              owner,
              grant.session_id,
              task,
            )
          {
            Ok(False) -> copied(grant.session_id, key(id))
            Ok(True) -> reply.problem("ask_the_person", 409)
            Error(_) -> reply.problem("try_again", 503)
          }
        "download" -> copied(key(id), grant.session_id)
        _ ->
          case files.list(context.database, session_id: key(id)) {
            Ok(found) -> answer(found)
            Error(refusal) -> file_api.refused(refusal)
          }
      }
    }
  }
}
