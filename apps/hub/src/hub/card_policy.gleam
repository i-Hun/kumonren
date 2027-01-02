//// What a run of a personal card would ask its person about, whatever
//// conversation starts it.

import gleam/bool
import gleam/dict
import gleam/option.{None, Some}
import gleam/result
import hub/autonomy
import hub/ceiling
import hub/context.{type Context}
import hub/person_calls.{type Unread, ByLevel, ByPerson, ByProgram, Unread}
import hub/team_board/shared
import person_autonomy
import pog
import task_stuck
import tasks

/// The limits of the card and of what led to it, inside the settings of the
/// person and the mode of the conversation that made it.
pub fn of(
  context: Context,
  db: pog.Connection,
  person: String,
  task: String,
) -> Result(person_autonomy.Resolved, Unread) {
  let board = "person/" <> person
  use context <- result.try(
    ceiling.of_cards(context, db, board, [task])
    |> result.replace_error(Unread),
  )
  use origin <- result.try(
    task_stuck.origin_of(db, board, task) |> result.replace_error(Unread),
  )
  case origin {
    None -> person_calls.resolve(context, db, person, None)
    Some(origin) -> {
      use found <- result.map(person_calls.of_session(
        context,
        db,
        person,
        origin,
      ))
      case found {
        ByPerson(resolved:, ..) | ByProgram(resolved:) -> resolved
        ByLevel(..) -> unlimited(context)
      }
    }
  }
}

/// Whether the conversation `writer` asks more than a run of this card would,
/// so that its words in the card would run with more autonomy than it has. `db`
/// is the transaction of the write.
pub fn above(
  context: Context,
  db: pog.Connection,
  person: String,
  writer: String,
  task: tasks.Task,
) -> Result(Bool, Unread) {
  use origin <- result.try(
    task_stuck.origin_of(db, "person/" <> person, task.task_id)
    |> result.replace_error(Unread),
  )
  // Without a creator only a card of the agent runs by itself.
  use <- bool.guard(
    origin == None && task.assignee != Some(shared.agent),
    Ok(False),
  )
  use found <- result.try(person_calls.of_session(context, db, person, writer))
  use mine <- result.try(case found {
    ByPerson(resolved:, ..) | ByProgram(resolved:) -> Ok(resolved)
    ByLevel(..) ->
      ceiling.of_session(context, db, writer)
      |> result.map(unlimited)
      |> result.replace_error(Unread)
  })
  use theirs <- result.map(of(context, db, person, task.task_id))
  person_autonomy.stricter(mine, than: theirs)
}

/// What holds where only the level does.
pub fn unlimited(context: Context) -> person_autonomy.Resolved {
  let settings =
    person_autonomy.Settings(
      mode: person_autonomy.Yolo,
      changes: dict.new(),
      tools: dict.new(),
    )
  person_autonomy.resolve(autonomy.ceiling(context.autonomy), settings, None)
}
