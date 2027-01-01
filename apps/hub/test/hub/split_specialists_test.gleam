//// Which agents a claim lists as specialists, and what listing them costs.

import agent_fence
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/agent_powers
import hub/agent_support
import hub/context.{type Context, Context}
import hub/split_rights
import hub/statement_counter
import hub/support
import hub/team_board_support.{type World} as board
import hub/written_agent
import people
import rights
import skill_curator
import skill_hub
import wisp
import wisp/simulate

/// What the claim of a lead in a conversation of the team says.
fn listed(
  context: Context,
  world: World,
  lead: Option(written_agent.Answering),
) -> String {
  let right =
    rights.SessionRight(people.local_user.id, Some("team/" <> world.team), [])
  let response =
    split_rights.of_claim(
      context,
      right,
      lead,
      [agent_powers.split_task],
      fn(fields) {
        wisp.json_response(json.to_string(json.object(fields)), 200)
      },
    )
  assert response.status == 200
  simulate.read_body(response)
}

fn agent(world: World, scope: String, named: String) -> String {
  let name = support.fresh("a")
  agent_support.publish(world.database, scope, name, 1, named, "Help.")
  name
}

fn share(world: World, scope: String, name: String) -> Nil {
  share_with(world, scope, name, "team/" <> world.team)
}

fn share_with(world: World, scope: String, name: String, with: String) -> Nil {
  let assert Ok(_) =
    skill_hub.change_access(
      skill_hub.postgres(world.database),
      scopes: [scope],
      scope:,
      name:,
      with:,
      grant: skill_hub.given,
      seen: 0,
      person: "other",
    )
  Nil
}

pub fn listing_specialists_costs_the_same_for_more_agents_test() -> Nil {
  use world <- board.with_world
  let foreign = "team/" <> support.fresh("foreign")
  let shared = agent(world, foreign, "")
  share(world, foreign, shared)
  let first = agent(world, "company", "")
  use database, heard <- statement_counter.with_database
  let context = Context(..world.context, database:)
  let count = fn() {
    statement_counter.capture(heard, fn() { listed(context, world, None) })
  }
  let #(before, statements) = count()
  assert string.contains(before, "company/" <> first)
  assert string.contains(before, foreign <> "/" <> shared)
  let more = list.map([1, 2, 3], fn(_) { agent(world, "company", "") })
  let #(after, more_statements) = count()
  list.each(more, fn(name) {
    assert string.contains(after, "company/" <> name)
  })
  assert list.length(more_statements) == list.length(statements)
}

pub fn unusable_agents_are_not_listed_as_specialists_test() -> Nil {
  use world <- board.with_world
  let db = world.database
  let usable = agent(world, "company", "")
  let quarantined = agent(world, "company", "")
  let retired = agent(world, "company", "")
  let archived = agent(world, "company", "")
  let wider = agent(world, "company", "tools: [send]\n")
  let foreign = "team/" <> support.fresh("foreign")
  let not_shared = agent(world, foreign, "")
  // Listed for the company, but running it takes a share with the team.
  let advertised = agent(world, foreign, "")
  share_with(world, foreign, advertised, "company")
  let assert Ok(Nil) =
    agent_fence.record(
      db,
      "company",
      quarantined,
      agent_fence.Decision(1, True, "other", "test", [], 0),
    )
  let assert Ok(Nil) =
    agent_fence.record_retirement(
      db,
      "company",
      retired,
      1,
      retired: True,
      actor: "other",
    )
  let assert Ok(True) =
    skill_curator.archive(
      db,
      "company",
      archived,
      archived: True,
      run: None,
      by: "other",
    )
  let text =
    "---\nname: lead\ndescription: Lead.\ntools: [sandbox, split_task]\n---\nHelp."
  let assert Some(lead) = skill_hub.agent([skill_hub.File("AGENT.md", text)])
  let lead = written_agent.Answering("lead", "company/lead:1", lead)
  let claim = listed(world.context, world, Some(lead))
  assert string.contains(claim, "company/" <> usable)
  let unusable = [
    quarantined,
    retired,
    archived,
    wider,
    not_shared,
    advertised,
  ]
  list.each(unusable, fn(name) {
    assert !string.contains(claim, name)
  })
}

/// Dispatch asks for an agent by name, so no list has left it out before.
pub fn an_archived_agent_is_refused_by_name_test() -> Nil {
  use world <- board.with_world
  let name = agent(world, "company", "")
  let right =
    rights.SessionRight(people.local_user.id, Some("team/" <> world.team), [])
  let check = fn() {
    split_rights.check(world.context, right, None, None, "company/" <> name)
  }
  let assert Ok(_) = check()
  let assert Ok(True) =
    skill_curator.archive(
      world.database,
      "company",
      name,
      archived: True,
      run: None,
      by: "other",
    )
  assert check()
    == Error(split_rights.Refused("that agent is not there for this person"))
}
