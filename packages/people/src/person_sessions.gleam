//// The sessions of one person, apart from their account: ending them all, and
//// the grant under which one of the recovery account began.

import gleam/list
import gleam/result
import gleam/string
import people/secret
import people/store/sql
import pog

pub type Failure {
  NotStored(detail: String)
}

pub fn end_all(
  database: pog.Connection,
  person_id: String,
) -> Result(Nil, Failure) {
  sql.end_sessions_of(database, person_id)
  |> result.replace(Nil)
  |> result.map_error(not_stored)
}

/// Says under which grant the session of this cookie began.
pub fn bind(
  database: pog.Connection,
  cookie cookie: String,
  grant grant: Int,
) -> Result(Nil, Failure) {
  case secret.from_text(cookie) {
    Ok(secret) ->
      sql.bind_recovery(database, secret.digest(secret), grant)
      |> result.replace(Nil)
      |> result.map_error(not_stored)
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
  NotStored(string.inspect(error))
}
