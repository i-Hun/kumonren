//// The conversations of a person that hold something to erase.

import files
import gleam/list
import gleam/result
import gleam/set
import people
import pog
import rights
import session_erasure
import storage

/// Their conversations that have a message or a file. The local user names
/// theirs without an entry in `rights`: they have all that are nobody else's.
pub fn of(
  database: pog.Connection,
  person_id: String,
) -> Result(List(String), storage.Failure) {
  use messaged <- result.try(session_erasure.all(database))
  use ages <- result.try(files.ages(database, older_than_days: 0))
  let there =
    set.from_list(list.append(
      messaged,
      list.map(ages, fn(age) { age.session_id }),
    ))
  case person_id == people.local_user.id {
    True -> {
      use owned <- result.map(rights.sessions_of_all(database))
      let others =
        owned
        |> list.filter(fn(row) { row.0 != person_id })
        |> list.map(fn(row) { row.1.0 })
        |> set.from_list
      set.to_list(set.difference(there, others))
    }
    False -> {
      use owned <- result.map(rights.sessions_of_person(database, person_id))
      list.map(owned, fn(one) { one.0 })
      |> list.filter(set.contains(there, _))
    }
  }
}
