//// The limits of teams and cards in a rights file: an older database gets the
//// strictest of its own and the newer ones.

import autonomy_ceiling
import gleam/bool
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/set.{type Set}
import person_autonomy.{type Level}
import pog
import storage

/// By board and task, which is empty for the board itself.
pub type Limits =
  Dict(#(String, String), Level)

pub fn lines(
  db: pog.Connection,
  erased: Set(String),
) -> Result(List(List(String)), storage.Failure) {
  use limits <- result.map(autonomy_ceiling.all(db))
  use #(board, task, level) <- list.filter_map(limits)
  use <- bool.guard(erased_board(board, erased), Error(Nil))
  // A line has no empty field.
  let task = option.map(task, list.wrap) |> option.unwrap([])
  let word = person_autonomy.level_word(level)
  Ok(list.flatten([["autonomy-limit", board], task, [word]]))
}

/// The fields after the name of the line. `Error` for unsupported levels and
/// limits named twice.
pub fn read(
  limits: Limits,
  fields: List(String),
) -> Result(Limits, person_autonomy.UnknownLevel) {
  use #(key, word) <- result.try(case fields {
    [board, word] -> Ok(#(#(board, ""), word))
    [board, task, word] -> Ok(#(#(board, task), word))
    _ -> Error(person_autonomy.UnknownLevel)
  })
  use <- bool.guard(
    dict.has_key(limits, key),
    Error(person_autonomy.UnknownLevel),
  )
  use level <- result.try(person_autonomy.level(word))
  use <- bool.guard(
    level == person_autonomy.CriticalOnly,
    Error(person_autonomy.UnknownLevel),
  )
  Ok(dict.insert(limits, key, level))
}

pub fn reconcile(
  tx: pog.Connection,
  limits: Limits,
  erased: Set(String),
) -> Result(Nil, storage.Failure) {
  use #(#(board, task), newer) <- list.try_each(dict.to_list(limits))
  use <- bool.guard(erased_board(board, erased), Ok(Nil))
  use limits <- result.try(autonomy_ceiling.of_board(tx, board))
  let #(task, held) = case task {
    "" -> #(None, limits.board)
    _ -> #(Some(task), autonomy_ceiling.of_task(limits, task))
  }
  let level = person_autonomy.strictest(held, newer)
  use <- bool.guard(level == held, Ok(Nil))
  autonomy_ceiling.set(tx, board:, task:, level:) |> result.replace(Nil)
}

fn erased_board(board: String, erased: Set(String)) -> Bool {
  case board {
    "person/" <> person -> set.contains(erased, person)
    _ -> False
  }
}
