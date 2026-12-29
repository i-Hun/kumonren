//// The people of the installation as lines of text, for the command line.

import gleam/list
import gleam/result
import gleam/string
import people
import pog

/// Everybody who signed in or asked to: id, state, name and subject.
pub fn list(database: pog.Connection) -> Result(String, people.Refusal) {
  use everybody <- result.map(people.everybody(people.postgres(database)))
  list.map(everybody, line) |> string.join("\n")
}

/// People choose their names, so a name is quoted: it must not steer a terminal
/// or look like another line.
fn line(listed: people.Listed) -> String {
  let people.Listed(person:, status:, ..) = listed
  let state = case status {
    people.Disabled -> "disabled"
    people.Waiting -> "waiting"
    people.Active -> "active"
    people.MustSignIn -> "signed out"
  }
  [
    person.id,
    state,
    string.inspect(person.name),
    string.inspect(person.subject),
  ]
  |> string.join("  ")
}
