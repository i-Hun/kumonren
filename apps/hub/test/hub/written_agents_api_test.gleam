//// The agents that a person may choose, and what one can name, through the
//// router on PostgreSQL.

import gleam/http.{Get}
import gleam/http/request
import gleam/list
import gleam/string
import hub/agent_support
import hub/skill_support.{type Skills}
import hub/support
import wisp/simulate

fn read(
  skills: Skills,
  path: String,
  query: List(#(String, String)),
) -> #(Int, String) {
  simulate.request(Get, "/api/v1/" <> path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> request.set_query(query)
  |> support.send(skills.context, _)
}

/// An agent in use in the scope, under a name of its own.
fn agent(skills: Skills, scope: String) -> String {
  let name = support.fresh("a")
  agent_support.publish(skills.context.db, scope, name, 1, "", "Help.")
  name
}

fn named(answer: String, scope: String, name: String) -> Bool {
  string.contains(answer, "\"agent\":\"" <> scope <> "/" <> name <> "\"")
}

pub fn each_conversation_offers_the_agents_that_work_in_it_test() -> Nil {
  use skills <- skill_support.with_skills
  let mine = agent(skills, skill_support.mine)
  let ours = agent(skills, skills.team)
  let theirs = agent(skills, skills.foreign)

  let assert #(200, own) = read(skills, "written-agents", [])
  assert named(own, skill_support.mine, mine)
  assert named(own, skills.team, ours)
  assert !named(own, skills.foreign, theirs)
  // A skill is not offered.
  assert !string.contains(own, skills.name)

  let assert "team/" <> team = skills.team
  let assert #(200, of_team) = read(skills, "written-agents", [#("team", team)])
  assert named(of_team, skills.team, ours)
  // The own agents of a person work nowhere else.
  assert !named(of_team, skill_support.mine, mine)

  let assert "team/" <> foreign = skills.foreign
  let assert #(404, _) = read(skills, "written-agents", [#("team", foreign)])
  Nil
}

pub fn an_agent_of_a_team_can_name_only_what_the_team_has_test() -> Nil {
  use skills <- skill_support.with_skills
  let name = support.fresh("u")
  let text = fn(scope) {
    skill_support.published_by_others(skills.context.db, scope, name)
  }
  text(skill_support.mine)
  text(skills.team)

  let assert #(200, of_team) =
    read(skills, "agent-parts", [#("scope", skills.team)])
  assert string.contains(of_team, "\"name\":\"sandbox\"")
  assert string.contains(of_team, "\"name\":\"" <> skills.team <> "/" <> name)
  assert !string.contains(
    of_team,
    "\"name\":\"" <> skill_support.mine <> "/" <> name,
  )

  let assert #(200, own) =
    read(skills, "agent-parts", [#("scope", skill_support.mine)])
  [skill_support.mine, skills.team]
  |> list.each(fn(scope) {
    assert string.contains(own, "\"name\":\"" <> scope <> "/" <> name)
  })

  // Only for whoever writes there.
  let assert #(403, _) = read(skills, "agent-parts", [#("scope", "company")])
  let assert #(404, _) =
    read(skills, "agent-parts", [#("scope", skills.foreign)])
  let assert #(422, _) = read(skills, "agent-parts", [])
  Nil
}

pub fn a_draft_is_listed_as_what_it_is_meant_to_be_test() -> Nil {
  use skills <- skill_support.with_skills
  let _ = skill_support.draft(skills, skill_support.mine, "1", "A skill.")
  let assert #(200, listed) = read(skills, "skills", [])
  assert string.contains(listed, skills.name)
  assert string.contains(listed, "\"state\":\"draft\",\"agent\":false")
}
