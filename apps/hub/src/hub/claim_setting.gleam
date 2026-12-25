//// How long an engine keeps a claimed turn without a word, and how many turns of
//// one person engines work on at once.

import gleam/int
import gleam/result
import sessions

pub type Claims {
  Claims(seconds: Int, turns_per_person: Int)
}

/// An error names the variable.
pub fn read(get: fn(String) -> Result(String, Nil)) -> Result(Claims, String) {
  // A renewal comes every third of it, and that takes at least a second.
  use seconds <- result.try(number(
    get,
    "KUMOREN_CLAIM_SECONDS",
    default: 20,
    from: 3,
    to: 900,
  ))
  use turns_per_person <- result.map(number(
    get,
    "KUMOREN_TURNS_PER_PERSON",
    default: sessions.turns_per_person,
    from: 1,
    to: 100,
  ))
  Claims(seconds:, turns_per_person:)
}

fn number(
  get: fn(String) -> Result(String, Nil),
  name: String,
  default default: Int,
  from minimum: Int,
  to maximum: Int,
) -> Result(Int, String) {
  case get(name) {
    Error(Nil) -> Ok(default)
    Ok(text) ->
      case int.parse(text) {
        Ok(number) if number >= minimum && number <= maximum -> Ok(number)
        _ -> Error(name)
      }
  }
}
