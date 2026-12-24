//// Who acts for a program (ADR-0065). With a key of a person it is that person.
//// A key of a team belongs to nobody, so a principal of its own acts, a member
//// of the team that no company knows. Whether its key still works is the
//// question of `hub/key_session`, asked at every step of a turn as for a person.

import api_keys.{type Key}
import people.{type Person}

/// The principal of a key of a team, where the hub wants a person.
pub fn service(key: Key) -> Person {
  people.Person(
    id: api_keys.principal(key),
    issuer: "api_key",
    subject: key.id,
    name: key.name,
  )
}

/// Asks about a person. For the principal of a key nobody has to be there.
pub fn or_service(
  person: fn(String) -> Result(answer, people.Refusal),
  service service: answer,
) -> fn(String) -> Result(answer, people.Refusal) {
  fn(id) {
    case api_keys.key_of_principal(id) {
      Ok(_) -> Ok(service)
      Error(Nil) -> person(id)
    }
  }
}
