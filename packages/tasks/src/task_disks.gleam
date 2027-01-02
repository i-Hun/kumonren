//// The disks that cards of personal agents keep until they are closed.

import gleam/list
import gleam/option.{type Option}
import gleam/result
import pog
import storage
import tasks/disks/sql

pub type Disk {
  Disk(name: String, board_id: String, task_id: String)
}

/// Notes that the card has the disk of this name. A repeat changes nothing.
pub fn keep(db: pog.Connection, disk: Disk) -> Result(Nil, storage.Failure) {
  storage.write(db, sql.keep(_, disk.name, disk.board_id, disk.task_id))
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

/// The disks of closed cards that are still there.
pub fn closed(db: pog.Connection) -> Result(List(Disk), storage.Failure) {
  sql.closed(db)
  |> result.map(fn(found) {
    use row <- list.map(found.rows)
    Disk(row.name, row.board_id, row.task_id)
  })
  |> result.map_error(storage.failure)
}

/// The disk is gone.
pub fn forget(
  db: pog.Connection,
  name: String,
) -> Result(Nil, storage.Failure) {
  storage.write(db, sql.forget(_, name))
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

/// The names of all disks of cards.
pub fn names(db: pog.Connection) -> Result(List(String), storage.Failure) {
  sql.names(db)
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.name }) })
  |> result.map_error(storage.failure)
}

pub fn on_board(
  db: pog.Connection,
  board_id: String,
  name: String,
) -> Result(Bool, storage.Failure) {
  card(db, board_id, name) |> result.map(option.is_some)
}

/// The card of the board that has the disk of this name.
pub fn card(
  database: pog.Connection,
  board_id: String,
  name: String,
) -> Result(Option(String), storage.Failure) {
  sql.on_board(database, board_id, name)
  |> result.map(fn(found) {
    list.map(found.rows, fn(row) { row.task_id })
    |> list.first
    |> option.from_result
  })
  |> result.map_error(storage.failure)
}

/// Forgets every disk of the board and names them, so that they are removed:
/// the person is erased.
pub fn take_board(
  db: pog.Connection,
  board_id: String,
) -> Result(List(String), storage.Failure) {
  storage.write(db, sql.take_board(_, board_id))
  |> result.map(fn(found) { list.map(found.rows, fn(row) { row.name }) })
  |> result.map_error(storage.failure)
}
