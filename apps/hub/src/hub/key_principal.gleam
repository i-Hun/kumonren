//// The principal of a key of a team is no person: the provider knows nothing
//// of it. It is active exactly while its key works, so a turn that the key
//// began stops with it. Everybody else is asked about as before.

import api_keys
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import people

/// The issuer of the person behind a request with a key; the subject is the key.
pub const issuer = "api_key"

/// The key that sends for this person, `None` when a person sends.
pub fn sender(person: people.Person) -> Option(String) {
  case person.issuer == issuer {
    True -> Some(person.subject)
    False -> None
  }
}

pub fn active(
  keys: api_keys.Store,
  person: fn(String) -> Result(Bool, people.Refusal),
) -> fn(String) -> Result(Bool, people.Refusal) {
  fn(id) {
    case api_keys.key_of_principal(id) {
      Ok(key) -> works(keys, key)
      Error(Nil) -> person(id)
    }
  }
}

pub fn start(
  keys: api_keys.Store,
  person: fn(String) -> Result(people.Start, people.Refusal),
) -> fn(String) -> Result(people.Start, people.Refusal) {
  fn(id) {
    case api_keys.key_of_principal(id) {
      Ok(key) ->
        works(keys, key)
        |> result.try(fn(works) {
          case works {
            True -> Ok(people.MayStart)
            False -> Error(people.NotSignedIn)
          }
        })
      Error(Nil) -> person(id)
    }
  }
}

fn works(keys: api_keys.Store, id: String) -> Result(Bool, people.Refusal) {
  case api_keys.working(keys, id) {
    Ok(_) -> Ok(True)
    Error(api_keys.NotFound) -> Ok(False)
    Error(api_keys.TryAgain) -> Error(people.TryAgain("keys"))
    Error(api_keys.Failed(detail:)) -> Error(people.Failed(detail))
    Error(api_keys.Invalid(_) as refusal)
    | Error(api_keys.TooMany(_) as refusal) ->
      Error(people.Failed(string.inspect(refusal)))
  }
}
