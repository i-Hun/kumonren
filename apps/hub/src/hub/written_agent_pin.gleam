//// Encode and read the durable publication pin of an agent turn.

import audit
import gleam/dict
import gleam/list
import gleam/option.{type Option}
import gleam/result
import skill_hub

pub const kind = "agent.version"

pub fn recorded(events: List(audit.Recorded)) -> Option(audit.Event) {
  list.find(events, fn(found) { found.event.kind == kind })
  |> result.map(fn(found) { found.event })
  |> option.from_result
}

pub type InvalidPin {
  InvalidPin
}

pub fn version(
  pin: audit.Event,
) -> Result(#(String, String, Int, String), InvalidPin) {
  use scope <- result.try(code(pin, "scope"))
  use name <- result.try(code(pin, "name"))
  use sha <- result.try(code(pin, "sha256"))
  case dict.get(pin.facts, "version") {
    Ok(audit.Number(version)) -> Ok(#(scope, name, version, sha))
    Ok(audit.Code(_)) | Error(Nil) -> Error(InvalidPin)
  }
}

fn code(pin: audit.Event, key: String) -> Result(String, InvalidPin) {
  case dict.get(pin.facts, key) {
    Ok(audit.Code(value)) -> Ok(value)
    Ok(audit.Number(_)) | Error(Nil) -> Error(InvalidPin)
  }
}

pub fn event(
  turn_id: String,
  scope: String,
  name: String,
  text: skill_hub.Skill,
) -> audit.Event {
  let facts = [
    #("scope", audit.Code(scope)),
    #("name", audit.Code(name)),
    #("version", audit.Number(text.version)),
    #("sha256", audit.Code(text.sha256)),
  ]
  audit.Event(turn_id:, kind:, facts: dict.from_list(facts))
}
