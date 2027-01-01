//// Publication scopes for a personal or team conversation. These rules also
//// apply inside message intake, where there is no engine or HTTP context.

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
import skill_batch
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
  use found <- result.try(agents(store, right, [#(scope, name)]))
  one(found, #(scope, name))
}

/// `agent` for many agents, given as scope and name, with a fixed number of
/// queries. Take each answer out with `one`.
pub fn agents(
  store: skill_hub.Store,
  right: rights.SessionRight,
  wanted: List(#(String, String)),
) -> Result(Agents, skill_hub.Refusal) {
  let in_team = case right.team {
    None -> True
    Some(team) -> list.contains(right.scopes, team)
  }
  let wanted =
    list.filter(wanted, fn(agent) {
      in_team && vouched(agent.0, right.person, right.team)
    })
  let working = for_conversation(right.scopes, right.team)
  // The company's own agents need no share; others need a targeted one.
  skill_batch.read(
    store,
    own: working,
    sharing: targeted(working),
    wanted:,
    label: in_use,
  )
}

pub type Agents =
  dict.Dict(#(String, String), Result(skill_hub.Skill, skill_hub.Refusal))

pub fn one(
  found: Agents,
  wanted: #(String, String),
) -> Result(skill_hub.Skill, skill_hub.Refusal) {
  let denied = Error(skill_hub.Refused(registry.NotFound))
  use skill <- result.try(dict.get(found, wanted) |> result.unwrap(denied))
  case skill.agent {
    True -> Ok(skill)
    False -> denied
  }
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
