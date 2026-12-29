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
  use scopes <- result.try(skills.scopes(context, person, rights.Use))
  working_scope.agent(
    skills.store(context),
    rights.SessionRight(person, team, scopes),
    address.scope,
    address.name,
  )
  |> result.map_error(Skill)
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
