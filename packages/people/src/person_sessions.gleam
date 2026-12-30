//// The sessions of one person, apart from their account: the grant under which
//// one of the recovery account began, and ending those of other grants.

import gleam/list
import gleam/result
import gleam/string
import people/secret
import people/store/sql
import pog
import storage

pub type Failure {
  NotStored(detail: String)
  /// A defect of ours: asking again would not help.
  Broken(detail: String)
}

/// Ends the sessions that did not begin under the grant `current`, `0` for no
/// grant: all of them then.
pub fn end_others(
  database: pog.Connection,
  person_id: String,
  current current: Int,
) -> Result(Nil, Failure) {
  sql.end_other_grants(database, person_id, current)
  |> result.replace(Nil)
  |> result.map_error(not_stored)
}

/// Says under which grant the session of this cookie began. An error when
/// there is no such session to say it of.
pub fn bind(
  database: pog.Connection,
  cookie cookie: String,
  grant grant: Int,
) -> Result(Nil, Failure) {
  case secret.from_text(cookie) {
    Ok(secret) ->
      case sql.bind_recovery(database, secret.digest(secret), grant) {
        Ok(pog.Returned(rows: [_], ..)) -> Ok(Nil)
        Ok(_) -> Error(NotStored("no session to bind"))
        Error(error) -> Error(not_stored(error))
      }
    Error(secret.NotASecret) -> Error(NotStored("not a session"))
  }
}

/// Is the session of this cookie one that began under this grant.
pub fn began_under(
  database: pog.Connection,
  cookie cookie: String,
  grant grant: Int,
) -> Result(Bool, Failure) {
  case secret.from_text(cookie) {
    Ok(secret) ->
      sql.read_recovery(database, secret.digest(secret))
      |> result.map(fn(found) {
        list.any(found.rows, fn(row) { row.recovery_grant == grant })
      })
      |> result.map_error(not_stored)
    Error(secret.NotASecret) -> Ok(False)
  }
}

fn not_stored(error: pog.QueryError) -> Failure {
  case storage.failure(error) {
    storage.Unavailable -> NotStored(string.inspect(error))
    storage.Constraint(_) | storage.Defect(_) -> Broken(string.inspect(error))
  }
}
