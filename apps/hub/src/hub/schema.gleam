//// Whether this hub and the schema of its database fit. The migrations of a
//// release run first, and its hubs replace the older ones while those serve: a
//// newer schema is no reason to stop, unless it says so itself.

import gleam/int
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import installation
import pog
import storage

/// The last file of `migrations/`. Each new one goes here too.
pub const newest = "0212_installation__oldest_hub.sql"

/// Why this hub must not work on the database.
pub type Misfit {
  Behind
  /// A hub has to know this migration, and this one is older.
  TooOld(oldest: Int)
  Unread(storage.Failure)
}

pub fn check(database: pog.Connection) -> Result(Nil, Misfit) {
  check_for(database, newest)
}

/// For a hub whose last migration is `newest`.
pub fn check_for(
  database: pog.Connection,
  newest: String,
) -> Result(Nil, Misfit) {
  use found <- result.try(
    installation.oldest_hub(database, newest)
    |> result.map_error(Unread),
  )
  case found {
    None -> Error(Behind)
    Some(oldest) ->
      case int.parse(string.slice(newest, 0, 4)) {
        Ok(known) if known >= oldest -> Ok(Nil)
        Ok(_) | Error(Nil) -> Error(TooOld(oldest))
      }
  }
}

/// A hub that does not fit any more, as after a restore or a migration that
/// takes something away, is `ended` with the reason. One that cannot ask is not
/// ready and goes on.
pub fn ready(database: pog.Connection, ended ended: fn(String) -> Nil) -> Bool {
  case check(database) {
    Ok(Nil) -> True
    Error(Unread(_)) -> False
    Error(Behind as misfit) | Error(TooOld(_) as misfit) -> {
      ended(misfit_to_string(misfit))
      False
    }
  }
}

pub fn misfit_to_string(misfit: Misfit) -> String {
  case misfit {
    Behind ->
      "the database lacks migration "
      <> newest
      <> " of this release. Run its migrations first."
    TooOld(oldest:) ->
      "the database needs a hub that knows migration "
      <> string.pad_start(int.to_string(oldest), to: 4, with: "0")
      <> ", and this one ends at "
      <> newest
      <> ". Start the newer release, or restore a backup from before its upgrade."
    Unread(storage.Unavailable) -> "database unavailable"
    Unread(storage.Defect(detail:))
    | Unread(storage.Constraint(name: detail)) ->
      "the database has not been migrated for this release, or cannot be read: "
      <> detail
  }
}
