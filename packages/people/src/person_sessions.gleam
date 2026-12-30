//// Every session of one person ends, without a word about their account.

import gleam/result
import gleam/string
import people/store/sql
import pog

pub type Failure {
  NotEnded(detail: String)
}

pub fn end_all(
  database: pog.Connection,
  person_id: String,
) -> Result(Nil, Failure) {
  sql.end_sessions_of(database, person_id)
  |> result.replace(Nil)
  |> result.map_error(fn(error) { NotEnded(string.inspect(error)) })
}
