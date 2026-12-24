//// Who acts for a program (ADR-0065). With a key of a person it is that person.
//// A key of a team belongs to nobody, so a principal of its own acts: a member
//// of the team that no company knows, there exactly as long as the key works.

import api_keys.{type Key}
import gleam/option.{None, Some}
import gleam/result
import people.{type Person}
import pog

/// The principal of a key of a team, where the hub wants a person.
pub fn service(key: Key) -> Person {
  people.Person(
    id: api_keys.principal(key),
    issuer: "api_key",
    subject: key.id,
    name: key.name,
  )
}

/// Whether work may go on, with the question about a person as `person`.
pub fn active(
  db: pog.Connection,
  person: fn(String) -> Result(Bool, people.Refusal),
) -> fn(String) -> Result(Bool, people.Refusal) {
  fn(id) {
    case api_keys.key_of_principal(id) {
      Ok(key_id) -> works(db, key_id)
      Error(Nil) -> person(id)
    }
  }
}

/// The same for new work.
pub fn start(
  db: pog.Connection,
  person: fn(String) -> Result(people.Start, people.Refusal),
) -> fn(String) -> Result(people.Start, people.Refusal) {
  fn(id) {
    case api_keys.key_of_principal(id) {
      Ok(key_id) ->
        case works(db, key_id) {
          Ok(True) -> Ok(people.MayStart)
          Ok(False) -> Error(people.NotSignedIn)
          Error(refusal) -> Error(refusal)
        }
      Error(Nil) -> person(id)
    }
  }
}

fn works(db: pog.Connection, key_id: String) -> Result(Bool, people.Refusal) {
  api_keys.find(db, key_id:)
  |> result.map(fn(found) {
    case found {
      Some(#(_, api_keys.Works)) -> True
      Some(#(_, api_keys.Expired)) | Some(#(_, api_keys.Revoked)) | None ->
        False
    }
  })
  |> result.map_error(fn(trouble) {
    case trouble {
      api_keys.TryAgain -> people.TryAgain("keys")
      api_keys.Failed(detail:) -> people.Failed(detail)
    }
  })
}
