//// The lead and the executors of split work, as the screen of a task shows
//// them. A conversation of a team belongs to one person, so only that person
//// gets what happens inside it. Other members get what the board already shows:
//// the title and the status. No reasoning, tool arguments or tool output here.

import delegation.{type Part, type Split}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/executor_turn
import hub/split_guard
import hub/task_json
import hub/team_board/delegation_run
import hub/team_board/shared.{type Board, type Problem}
import rights
import sessions
import task_threads
import tasks

/// `null` for a task that neither split off work nor is a part of a split.
pub fn of(
  board: Board,
  task_id: String,
  person: String,
) -> Result(Json, Problem) {
  use groups <- result.try(groups(board, task_id))
  case list.last(groups) {
    Error(Nil) -> Ok(json.null())
    Ok(latest) -> {
      use lead <- result.try(lead(board, latest, task_id, person))
      use parts <- result.map(
        list.try_map(groups, fn(group) {
          let payer = payer(board, group)
          list.try_map(group.parts, part(
            board,
            group,
            payer,
            _,
            task_id,
            person,
          ))
        }),
      )
      json.object([
        #("lead", lead),
        #("parts", json.preprocessed_array(list.flatten(parts))),
      ])
    }
  }
}

/// The split that made the task, or else those that the agent made while it
/// worked on it.
fn groups(board: Board, task_id: String) -> Result(List(Split), Problem) {
  let db = board.context.database
  use sessions <- result.try(
    task_threads.sessions_of(db, shared.id(board), task_id)
    |> shared.refusable,
  )
  use made <- result.try(
    list.try_map(sessions, fn(session) {
      delegation_run.stored(delegation.of_part(db, session))
    }),
  )
  use found <- result.map(case option.values(made) {
    [group, ..] -> Ok([group])
    [] ->
      list.try_map(sessions, fn(session) {
        delegation_run.stored(delegation.led_by(db, session))
      })
      |> result.map(list.flatten)
  })
  // A personal board holds the splits of its owner alone.
  list.filter(found, fn(group) {
    group.team == board.team
    && option.unwrap(board.owner, group.person) == group.person
  })
}

fn node(
  task_id: Option(String),
  title: Option(String),
  status: Option(tasks.Status),
  current: Bool,
  run: Json,
) -> Json {
  json.object([
    #("task_id", json.nullable(task_id, json.string)),
    #("title", json.nullable(title, json.string)),
    #(
      "status",
      json.nullable(option.map(status, task_json.status), json.string),
    ),
    #("current", json.bool(current)),
    #("run", run),
  ])
}

fn card(board: Board, task_id: String) -> Result(Option(tasks.Task), Problem) {
  case shared.get(board, task_id) {
    Ok(task) -> Ok(Some(task))
    // A part whose opening is still to come has no card yet.
    Error(problem) ->
      case problem == shared.Refused(tasks.UnknownTask) {
        True -> Ok(None)
        False -> Error(problem)
      }
  }
}

/// The conversation of a lead need not be a card: it may be a chat.
fn lead(
  board: Board,
  group: Split,
  shown: String,
  person: String,
) -> Result(Json, Problem) {
  let db = board.context.database
  let session = group.lead_session_id
  use task_id <- result.try(
    task_threads.task_of(db, shared.id(board), session) |> shared.refusable,
  )
  use found <- result.try(case task_id {
    Some(id) -> card(board, id)
    None -> Ok(None)
  })
  use run <- result.try(case group.person == person {
    False -> Ok(json.null())
    True -> {
      use name <- result.try(
        rights.session_name(db, session) |> result.map_error(shared.Members),
      )
      use turn <- result.try(kept_turn(board, Some(group.lead_turn_id)))
      case name {
        None -> Ok(json.null())
        // A lead keeps its drafts private, so none of its text is here.
        Some(name) ->
          delegation_run.of(
            board,
            session,
            name,
            turn,
            [payer(board, group)],
            "",
            False,
          )
      }
    }
  })
  case option.is_none(found) && group.person != person {
    True -> Ok(json.null())
    False ->
      Ok(node(
        task_id,
        option.map(found, fn(task) { task.title }),
        option.map(found, fn(task) { task.status }),
        task_id == Some(shown),
        run,
      ))
  }
}

fn part(
  board: Board,
  group: Split,
  payer: String,
  part: Part,
  shown: String,
  person: String,
) -> Result(Json, Problem) {
  use found <- result.try(card(board, part.task_id))
  use run <- result.map(case group.person == person {
    False -> Ok(json.null())
    True -> {
      use id <- result.try(
        delegation_run.stored(executor_turn.current(
          board.context.database,
          part,
        )),
      )
      use turn <- result.try(kept_turn(board, id))
      let name = shared.conversation_name(1, part.task_id)
      delegation_run.of(
        board,
        part.session_id,
        name,
        turn,
        [payer],
        part.instructions,
        True,
      )
    }
  })
  let title = case found {
    Some(task) -> task.title
    None -> part.title
  }
  node(
    Some(part.task_id),
    Some(title),
    option.map(found, fn(task) { task.status }),
    part.task_id == shown,
    run,
  )
}

/// The turn that the requests of every level below it are billed to. Erased
/// conversations leave no way up to it: then it is the lead that is known.
fn payer(board: Board, group: Split) -> String {
  split_guard.billed(board.context, group.lead_session_id, group.lead_turn_id)
  |> result.unwrap(group.lead_turn_id)
}

/// An erased turn leaves the row of its attempt: then there is none to show.
fn kept_turn(
  board: Board,
  id: Option(String),
) -> Result(Option(sessions.Turn), Problem) {
  case id {
    None -> Ok(None)
    Some(id) ->
      case sessions.read_turn(board.context.database, id) {
        Ok(state) -> Ok(Some(sessions.Turn(id, state)))
        Error(refusal) ->
          case refusal == sessions.UnknownTurn {
            True -> Ok(None)
            False -> Error(shared.Turn(refusal))
          }
      }
  }
}
