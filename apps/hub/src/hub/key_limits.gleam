//// What the owner of API keys may send. All keys of an owner share it.

import gleam/int
import gleam/result

pub type Limits {
  Limits(
    /// Requests of one owner in a minute.
    per_minute: Int,
    /// Bytes of the body of one request.
    body_bytes: Int,
  )
}

const per_minute_default = 120

/// The limit of the body of a request of a browser too.
const body_default = 200_000

/// `get` reads a setting; an `Error` is the name of a bad one.
pub fn read(get: fn(String) -> Result(String, Nil)) -> Result(Limits, String) {
  use per_minute <- result.try(number(
    get,
    "KUMOREN_KEY_REQUESTS_PER_MINUTE",
    per_minute_default,
  ))
  use body_bytes <- result.map(number(
    get,
    "KUMOREN_KEY_BODY_BYTES",
    body_default,
  ))
  Limits(per_minute:, body_bytes:)
}

fn number(
  get: fn(String) -> Result(String, Nil),
  name: String,
  default: Int,
) -> Result(Int, String) {
  case get(name) {
    // Compose passes an unset variable as an empty one.
    Error(Nil) | Ok("") -> Ok(default)
    Ok(given) ->
      case int.parse(given) {
        Ok(number) if number > 0 -> Ok(number)
        _ -> Error(name)
      }
  }
}
