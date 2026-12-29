//// The agents that a person may choose, and what one can name, through the
//// router on PostgreSQL.

import gleam/dynamic/decode
import gleam/http.{Get, Put}
import gleam/http/request
import gleam/json
import gleam/list
import gleam/string
import hub/agent_support
import hub/skill_support.{type Skills}
import hub/support
import skill_hub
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
  agent_support.publish(skills.context.database, scope, name, 1, "", "Help.")
  name
}

fn named(answer: String, scope: String, name: String) -> Bool {
  string.contains(answer, "\"agent\":\"" <> scope <> "/" <> name <> "\"")
}

fn decisions(cards: String, agent: String) -> #(Bool, Bool) {
  let card = {
    use name <- decode.field("agent", decode.string)
    use invoke <- decode.field("may_invoke", decode.bool)
    use edit <- decode.field("may_edit", decode.bool)
    decode.success(#(name, invoke, edit))
  }
  let assert Ok(all) =
    json.parse(cards, decode.at(["agents"], decode.list(card)))
  let assert Ok(#(_, invoke, edit)) = list.find(all, fn(row) { row.0 == agent })
  #(invoke, edit)
}

pub fn company_discovery_is_not_a_grant_to_run_or_edit_a_team_agent_test() -> Nil {
  use skills <- skill_support.with_skills
  let scope = skills.foreign
  let name = skills.name <> "-reviewer"
  let context = skills.context
  let secret = support.fresh("private")
  agent_support.publish(
    context.database,
    scope,
    name,
    1,
    "tools: [send]\n",
    secret,
  )
  let share = fn(with) {
    let assert Ok(_) =
      skill_hub.change_access(
        skill_hub.postgres(context.database),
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
  share("company")
  let assert #(200, cards) = read(skills, "written-agents", [])
  assert named(cards, scope, name)
  assert !string.contains(cards, secret)
  let session = support.fresh("session")
  let say = fn() {
    agent_support.say(context, session, "hello", scope <> "/" <> name)
  }
  assert say() == #(404, "{\"error\":\"unknown_agent\"}")
  let address = scope <> "/" <> name
  assert decisions(cards, address) == #(False, False)
  let caller = support.claimed(context, support.fresh("caller"))
  let ask = fn(id) {
    let arguments =
      json.object([
        #("agent", json.string(address)),
        #("question", json.string("Help?")),
      ])
    support.call(context, caller, caller.token, "send", id, [
      #("call_id", json.string(id)),
      #("tool", json.string("ask_agent")),
      #("arguments", json.string(json.to_string(arguments))),
    ])
  }
  let assert #(200, refusal) = ask("consult")
  assert string.contains(refusal, "agent unavailable")
  assert !string.contains(refusal, secret)
  let assert #(200, _) =
    support.call(context, caller, caller.token, "fail", "end", [
      #("code", json.string("over")),
    ])
  let key =
    support.post("/api/v1/keys", support.access_token, support.fresh("k"), [
      #("name", json.string("Discovery")),
      #("agent", json.string(address)),
      #("days", json.int(1)),
      #("limit_micro", json.int(1_000_000)),
    ])
  assert support.send(context, key) == #(404, "{\"error\":\"unknown_agent\"}")
  let base = support.fresh("base")
  let turn = support.claimed(context, base)
  let assert #(200, _) =
    support.call(context, turn, turn.token, "fail", "fail", [
      #("code", json.string("over")),
    ])
  let change =
    simulate.request(Put, "/api/v1/sessions/" <> base <> "/settings")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> simulate.json_body(json.object([#("agent", json.string(address))]))
  assert support.send(context, change)
    == #(404, "{\"error\":\"unknown_agent\"}")
  let assert #(404, hidden) =
    read(skills, "skills/" <> name, [#("scope", scope)])
  assert !string.contains(hidden, secret)
  let edit =
    skill_support.save_request(
      skill_support.Skills(..skills, name:),
      scope,
      "2",
      "Replace.",
    )
  assert skill_support.send(skills, edit).0 == 404
  share(skill_support.mine)
  let assert #(200, cards) = read(skills, "written-agents", [])
  assert decisions(cards, address) == #(True, False)
  assert support.send(context, change).0 == 200
  assert say().0 == 202
  assert skill_support.send(skills, edit).0 == 404
}

pub fn each_conversation_offers_the_agents_that_work_in_it_test() -> Nil {
  use skills <- skill_support.with_skills
  let mine = agent(skills, skill_support.mine)
  let ours = agent(skills, skills.team)
  let theirs = agent(skills, skills.foreign)

  let assert #(200, own) = read(skills, "written-agents", [])
  assert named(own, skill_support.mine, mine)
  assert named(own, skills.team, ours)
  assert decisions(own, skills.team <> "/" <> ours) == #(True, True)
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
    skill_support.published_by_others(skills.context.database, scope, name)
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
