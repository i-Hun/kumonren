//// The limits of teams and cards, kept in PostgreSQL. They only narrow what the
//// installation allows; the rules are in `person_autonomy`.

import autonomy/ceiling/postgres
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import person_autonomy.{type Level, ReadOnly, Unlimited}
import pog
import storage

/// The limits of one board: `team/NAME`, or `person/ID` of a personal one.
pub type Limits {
  Limits(board: Level, tasks: Dict(String, Level))
}

/// No limit on the board and on its cards.
pub fn none(limits: Limits) -> Bool {
  limits == Limits(Unlimited, dict.new())
}

pub fn of_board(
  database: pog.Connection,
  board: String,
) -> Result(Limits, storage.Failure) {
  use rows <- result.map(postgres.of_board(database, board))
  use limits, #(task, word) <- list.fold(rows, Limits(Unlimited, dict.new()))
  let level = stored(word)
  case task {
    "" -> Limits(..limits, board: level)
    _ -> Limits(..limits, tasks: dict.insert(limits.tasks, task, level))
  }
}

/// A word that nobody knows asks more, never less.
fn stored(word: String) -> Level {
  person_autonomy.level(word) |> result.unwrap(ReadOnly)
}

/// The limit of one card alone.
pub fn of_task(limits: Limits, task: String) -> Level {
  dict.get(limits.tasks, task) |> result.unwrap(Unlimited)
}

/// What holds for work on all of these cards of the board.
pub fn on(limits: Limits, tasks: List(String)) -> Level {
  use level, task <- list.fold(tasks, limits.board)
  person_autonomy.strictest(level, of_task(limits, task))
}

/// Sets the limit of the board, or of one card, and gives the one before.
/// `Unlimited` takes it away.
pub fn set(
  transaction: pog.Connection,
  board board: String,
  task task: Option(String),
  level level: Level,
) -> Result(Level, storage.Failure) {
  use Nil <- result.try(postgres.lock(transaction, board))
  use limits <- result.try(of_board(transaction, board))
  let before = case task {
    None -> limits.board
    Some(task) -> of_task(limits, task)
  }
  let task = option.unwrap(task, "")
  case level == Unlimited {
    True -> postgres.drop(transaction, board, task)
    False ->
      postgres.put(transaction, board, task, person_autonomy.level_word(level))
  }
  |> result.replace(before)
}

/// Whether the agent of this team asks before a critical action, as it does
/// unless a lead said otherwise.
pub fn team_asks(
  database: pog.Connection,
  board: String,
) -> Result(Bool, storage.Failure) {
  postgres.is_unasked_team(database, board)
  |> result.map(fn(unasked) { !unasked })
}

/// Sets it, and gives what held before.
pub fn set_team_asks(
  transaction: pog.Connection,
  board: String,
  asks: Bool,
) -> Result(Bool, storage.Failure) {
  use Nil <- result.try(postgres.lock(transaction, board))
  use before <- result.try(team_asks(transaction, board))
  postgres.set_unasked_team(transaction, board, !asks)
  |> result.replace(before)
}

/// The teams whose agent does not ask.
pub const unasked_teams = postgres.unasked_teams

/// Makes every team ask again, and says how many did not.
pub const ask_every_team = postgres.drop_unasked_teams

/// Keeps the limits of the board as they are until the transaction ends.
pub fn hold(
  transaction: pog.Connection,
  board: String,
) -> Result(Nil, storage.Failure) {
  postgres.hold(transaction, board)
}

/// Every limit: the board, the task or `None` for the board, and the level.
pub fn all(
  database: pog.Connection,
) -> Result(List(#(String, Option(String), Level)), storage.Failure) {
  use rows <- result.map(postgres.all(database))
  use #(board, task, word) <- list.map(rows)
  let task = case task {
    "" -> None
    _ -> Some(task)
  }
  #(board, task, stored(word))
}
