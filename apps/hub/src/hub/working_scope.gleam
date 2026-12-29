//// Publication scopes for a personal or team conversation. These rules also
//// apply inside message intake, where there is no engine or HTTP context.

import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/claimed_meter
import pog
import registry
import rights
import sessions
import skill_hub

pub const in_use = "production"

pub fn for_conversation(
  usable: List(String),
  team: Option(String),
) -> List(String) {
  case team {
    None -> usable
    Some(team) ->
      list.filter(usable, fn(scope) { scope == team || scope == "company" })
  }
}

/// Personal publications cannot be vouched for by a second person.
pub fn vouched(scope: String, owner: String, team: Option(String)) -> Bool {
  !string.starts_with(scope, "personal/")
  || { team == None && scope == "personal/" <> owner }
}

/// A company-wide share advertises a team agent. Running it requires the
/// owning scope or a grant to a specific working scope.
pub fn targeted(scopes: List(String)) -> List(String) {
  list.filter(scopes, fn(scope) { scope != "company" })
}

pub fn agent(
  store: skill_hub.Store,
  right: rights.SessionRight,
  scope: String,
  name: String,
) -> Result(skill_hub.Skill, skill_hub.Refusal) {
  let denied = Error(skill_hub.Refused(registry.NotFound))
  use <- bool.guard(!vouched(scope, right.person, right.team), denied)
  use <- bool.guard(
    case right.team {
      None -> False
      Some(team) -> !list.contains(right.scopes, team)
    },
    denied,
  )
  let working = for_conversation(right.scopes, right.team)
  let scopes = case scope {
    "company" -> working
    _ -> targeted(working)
  }
  use found <- result.try(skill_hub.read_skill(
    store,
    scopes:,
    scope:,
    name:,
    label: in_use,
  ))
  use <- bool.guard(!found.agent, denied)
  Ok(found)
}

/// Locking intake has already resolved any competing first choice. Check the
/// committed choice even for an implicit message, automation or a retry.
pub fn admit(
  tx: pog.Connection,
  session: String,
) -> Result(Nil, sessions.Refusal) {
  use chosen <- result.try(
    skill_hub.chosen_agents(tx, [session])
    |> result.replace_error(sessions.TryAgain),
  )
  case dict.get(chosen, session) {
    Error(Nil) -> Ok(Nil)
    Ok(choice) -> {
      use right <- result.try(
        claimed_meter.session_right(rights.in_transaction(tx), session)
        |> result.replace_error(sessions.TryAgain),
      )
      agent(skill_hub.postgres(tx), right, choice.scope, choice.name)
      |> result.replace(Nil)
      |> result.map_error(fn(reason) {
        case reason == skill_hub.Refused(registry.NotFound) {
          True -> sessions.UnknownSession
          False -> sessions.TryAgain
        }
      })
    }
  }
}
