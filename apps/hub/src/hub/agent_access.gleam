//// A company-wide share advertises a team agent. Running it requires the
//// owning scope or a grant to a specific working scope. Neither grants Write
//// or makes the publisher's connections available to the caller.

import agent_fence
import gleam/bool
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/set
import hub/context.{type Context}
import hub/skills.{type Address, type Stop, Skill}
import hub/working_scope
import registry
import rights
import skill_hub

/// Read the publication under invocation rights, never under discovery rights.
pub fn read(
  context: Context,
  person: String,
  team: Option(String),
  address: Address,
) -> Result(skill_hub.Skill, Stop) {
  let wanted = #(address.scope, address.name)
  use found <- result.try(read_all(context, person, team, [wanted]))
  working_scope.one(found, wanted) |> result.map_error(Skill)
}

/// `read` for many agents, given as scope and name, with a fixed number of
/// queries. Take each answer out with `working_scope.one`.
pub fn read_all(
  context: Context,
  person: String,
  team: Option(String),
  wanted: List(#(String, String)),
) -> Result(working_scope.Agents, Stop) {
  use scopes <- result.try(skills.scopes(context, person, rights.Use))
  working_scope.agents(
    skills.store(context),
    rights.SessionRight(person, team, scopes),
    wanted,
  )
  |> result.map_error(Skill)
}

/// The agent in the version in use and its description, `None` when the check
/// refuses its text.
pub fn text_of(
  found: working_scope.Agents,
  wanted: #(String, String),
) -> Result(Option(#(skill_hub.Agent, String)), Stop) {
  use skill <- result.map(
    working_scope.one(found, wanted) |> result.map_error(Skill),
  )
  skill_hub.agent(skill.files)
  |> option.map(fn(agent) { #(agent, skill.description) })
}

pub type Card {
  Card(agent: skill_hub.Found, may_invoke: Bool, may_edit: Bool, retired: Bool)
}

/// Resolve targeted shares in one catalog read, not one file read per card.
pub fn cards(
  context: Context,
  person: String,
  team: Option(String),
) -> Result(List(Card), Stop) {
  use scopes <- result.try(skills.working(context, person, team))
  let search = fn(scopes) {
    skill_hub.find_skills(
      skills.store(context),
      scopes:,
      label: working_scope.in_use,
      words: "",
    )
    |> result.map_error(Skill)
  }
  use all <- result.try(search(scopes))
  let found =
    list.filter(all, fn(card) {
      card.agent && working_scope.vouched(card.scope, person, team)
    })
  use <- bool.guard(found == [], Ok([]))
  use writable <- result.try(skills.scopes(context, person, rights.Write))
  let own = fn(agent: skill_hub.Found) { list.contains(scopes, agent.scope) }
  use shared <- result.try(case list.all(found, own) {
    True -> Ok(set.new())
    False -> {
      use targets <- result.map(search(working_scope.targeted(scopes)))
      set.from_list(targets)
    }
  })
  use agent <- list.try_map(found)
  let permitted = own(agent) || set.contains(shared, agent)
  use retired <- result.try(
    agent_fence.retired(context.database, agent.scope, agent.name)
    |> result.replace_error(Skill(skill_hub.Refused(registry.TryAgain))),
  )
  use blocked <- result.map(case permitted {
    False -> Ok(True)
    True ->
      agent_fence.blocked(context.database, agent.scope, agent.name)
      |> result.replace_error(Skill(skill_hub.Refused(registry.TryAgain)))
  })
  let may_edit = list.contains(writable, agent.scope)
  Card(agent, !blocked && !retired, may_edit, retired)
}
