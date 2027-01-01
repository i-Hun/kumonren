//// The settings that the one person of a personal installation sets in the web
//// UI, kept by their names of the environment. The only file that other
//// packages import.

import gleam/result
import installation/domain
import installation/load/handler as load_handler
import installation/load/postgres as load_postgres
import installation/ports
import installation/reseal/postgres as reseal_postgres
import installation/save/handler as save_handler
import installation/save/postgres as save_postgres
import pog

/// The vault of the caller.
pub type Seals =
  ports.Seals

pub type SealFailure =
  ports.SealFailure

pub const unsealable = ports.Unsealable

pub fn seals(
  seal seal: fn(String, String) -> Result(String, SealFailure),
  open open: fn(String, String) -> Result(String, SealFailure),
) -> Seals {
  ports.Seals(seal:, open:)
}

pub type Stored =
  load_handler.Stored

pub type Failure {
  NotAllowed(name: String)
  NotSealed
  Unavailable
  Changed
  Broken(detail: String)
}

pub const model_names = domain.model_names

pub const chat_names = domain.chat_names

/// Every name that may be stored.
pub const names = domain.names

/// Stores `values` and drops those of `replaced` that are not among them, at
/// once. Gives the revision of this save.
pub fn save(
  database: pog.Connection,
  seals: Seals,
  replaced replaced: List(String),
  values values: List(#(String, String)),
) -> Result(Int, Failure) {
  save_handler.handle(database, seals, replaced, values)
  |> result.map_error(save_failure)
}

/// Saves only against the revision observed before checking the new settings.
pub fn save_if_current(
  database: pog.Connection,
  seals: Seals,
  revision revision: Int,
  replaced replaced: List(String),
  values values: List(#(String, String)),
) -> Result(Int, Failure) {
  use rows <- result.try(
    save_handler.prepare(seals, replaced, values)
    |> result.map_error(save_failure),
  )
  save_postgres.write_if_current(database, revision, replaced, rows)
  |> result.map_error(store_failure)
}

fn save_failure(failure: save_handler.Failure) -> Failure {
  case failure {
    save_handler.NotAllowed(name) -> NotAllowed(name)
    save_handler.NotSealed -> NotSealed
    save_handler.NotStored(error) -> store_failure(error)
  }
}

pub fn load(database: pog.Connection, seals: Seals) -> Result(Stored, Failure) {
  load_handler.handle(database, seals) |> result.map_error(store_failure)
}

/// Every sealed setting with its value as it is stored, for a caller whose
/// vault gets another secret.
pub const sealed = reseal_postgres.all

pub const replace_sealed = reseal_postgres.replace

pub fn mark_applied(
  database: pog.Connection,
  revision: Int,
) -> Result(Nil, Failure) {
  load_postgres.mark_applied(database, revision)
  |> result.map_error(store_failure)
}

/// The newest release seen, empty until one was.
pub fn latest(database: pog.Connection) -> Result(String, Failure) {
  load_postgres.latest(database) |> result.map_error(store_failure)
}

pub fn keep_latest(
  database: pog.Connection,
  version: String,
) -> Result(Nil, Failure) {
  load_postgres.keep_latest(database, version)
  |> result.map_error(store_failure)
}

fn store_failure(error: ports.StoreError) -> Failure {
  case error {
    ports.Unavailable -> Unavailable
    ports.Changed -> Changed
    ports.Broken(detail) -> Broken(detail)
  }
}
