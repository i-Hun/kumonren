//// Every session of one person ends, without a word about their account.

import gleam/result
import gleam/string
import people/store/sql
import pog

pub fn end_all(
  database: pog.Connection,
  person_id: String,
) -> Result(Nil, String) {
  sql.end_sessions_of(database, person_id)
  |> result.replace(Nil)
  |> result.map_error(string.inspect)
}
