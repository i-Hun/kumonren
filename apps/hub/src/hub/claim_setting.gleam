//// How long an engine keeps a claimed turn without a word, and how many turns of
//// one person engines work on at once.

import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company
import hub/model_retry
import sessions
import turn_progress

/// The claim settings of the hub.
pub type Claims {
  Claims(seconds: Int, turns_per_person: Int, stalls: turn_progress.Policy)
}

/// An error names the variable.
pub fn read(
  get: fn(String) -> Option(String),
) -> Result(Claims, company.Problem) {
  // A renewal comes every third of it, and that takes at least a second.
  use seconds <- result.try(number(
    get,
    "KUMONREN_CLAIM_SECONDS",
    default: 20,
    from: 3,
    to: 900,
  ))
  use turns_per_person <- result.try(number(
    get,
    "KUMONREN_TURNS_PER_PERSON",
    default: sessions.turns_per_person,
    from: 1,
    to: 100,
  ))
  use warn <- result.try(number(
    get,
    "KUMONREN_STALL_WARN_SECONDS",
    120,
    1,
    3600,
  ))
  use grace <- result.try(number(
    get,
    "KUMONREN_STALL_GRACE_SECONDS",
    60,
    1,
    3600,
  ))
  use attempts <- result.map(number(get, "KUMONREN_STALL_RECOVERIES", 2, 1, 5))
  Claims(
    seconds,
    turns_per_person,
    turn_progress.Policy(warn, grace, attempts, model_retry.turn_wait_ms / 1000),
  )
}

fn number(
  get: fn(String) -> Option(String),
  name: String,
  default default: Int,
  from minimum: Int,
  to maximum: Int,
) -> Result(Int, company.Problem) {
  case get(name) {
    None -> Ok(default)
    Some(text) ->
      case int.parse(text) {
        Ok(number) if number >= minimum && number <= maximum -> Ok(number)
        _ -> Error(company.Invalid(name))
      }
  }
}
