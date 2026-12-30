//// Which sandbox a turn may have, and whose files are in it.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/task_delivery
import hub/team_board/shared.{type Board, type Problem}
import pog
import rights.{type SessionRight}
import sessions
import storage
import task_disks

/// A key opens all files of a sandbox, so a turn gets one only for the sandbox
/// of its owner, for the disk of a card of its owner or, in a team and while the
/// disk of the person is busy, for its own. An old hub may have stored the name
/// of the local user. The empty name is no sandbox: only a person's own agent
/// works without one.
pub fn is_own(
  context: Context,
  right: SessionRight,
  turn_id: String,
  name: String,
) -> Result(Bool, storage.Failure) {
  case right.team, is_other(context, right, turn_id, name) {
    Some(_), _ -> Ok(name == sessions.sandbox_operations.turn_name(turn_id))
    None, False -> Ok(True)
    None, True ->
      task_disks.on_board(context.database, "person/" <> right.person, name)
  }
}

/// Whether the name is neither none, nor that of the turn, nor that of the
/// person. A turn that `is_own` allowed has then the disk of a card.
pub fn is_other(
  context: Context,
  right: SessionRight,
  turn_id: String,
  name: String,
) -> Bool {
  let own = option.map(context.sandbox, fn(all) { all.name_of(right.person) })
  name != ""
  && name != sessions.sandbox_operations.turn_name(turn_id)
  && own != Some(name)
}

/// The name of the disk that a card keeps until it is closed.
pub fn of_card(board_id: String, task_id: String) -> String {
  sessions.sandbox_operations.task_disk_name(shared.digest([board_id, task_id]))
}

/// The sandbox of the conversation of a card. A card of a personal board has a
/// disk of its own, recorded before its message, so that it is removed also when
/// nothing more happens. A team card gets a sandbox per turn: its files may come
/// from the accounts of one member.
pub fn for_card(board: Board, task_id: String) -> Result(String, Problem) {
  case board.owner, board.context.sandbox {
    Some(_), Some(_) -> {
      let board_id = shared.id(board)
      let name = of_card(board_id, task_id)
      task_disks.keep(
        board.context.database,
        task_disks.Disk(name, board_id, task_id),
      )
      |> result.map_error(fn(failure) {
        shared.Refused(task_delivery.failed(failure))
      })
      |> result.replace(name)
    }
    _, _ -> Ok(sessions.per_turn_sandbox)
  }
}

/// Whose files the engine finds in the sandbox.
pub fn home(card: Bool, other: Bool, turn_id: String, name: String) -> String {
  case name == sessions.sandbox_operations.turn_name(turn_id), card {
    False, _ if other -> "card"
    False, _ -> "kept"
    True, True -> "one_turn"
    True, False -> "main_busy"
  }
}

/// An empty name grants no sandbox.
pub fn granted(context: Context, name: String, home: String) -> json.Json {
  case access.sandbox(context), name {
    None, _ | Some(_), "" -> json.null()
    Some(launcher), name ->
      json.object([
        #("url", json.string(launcher.url)),
        #("name", json.string(name)),
        #("key", json.string(launcher.key(name))),
        #("home", json.string(home)),
      ])
  }
}

/// The disks to copy. That of a card stays also when its conversations are
/// deleted, so it is listed by the card too.
pub fn to_copy(database: pog.Connection) -> Result(String, storage.Failure) {
  use named <- result.try(sessions.sandbox_operations.personal(database))
  use cards <- result.map(task_disks.names(database))
  list.append(named, cards) |> list.unique |> string.join("\n")
}
