//// The templates of the platform (ADR-0104), through the router on PostgreSQL.

import gleam/dynamic/decode
import gleam/http.{Get, Put}
import gleam/http/request
import gleam/json
import gleam/list
import gleam/string
import hub/agent_templates
import hub/context.{type Context}
import hub/skill_support.{type Skills}
import hub/support
import wisp/simulate

type Offered {
  Offered(name: String, text: String, missing: List(String))
}

fn offered(context: Context, query: List(#(String, String))) -> List(Offered) {
  let assert #(200, body) =
    simulate.request(Get, "/api/v1/agent-templates")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> request.set_query(query)
    |> support.send(context, _)
  let template = {
    use name <- decode.field("name", decode.string)
    use text <- decode.field("text", decode.string)
    use missing <- decode.field("missing", decode.list(decode.string))
    decode.success(Offered(name:, text:, missing:))
  }
  let assert Ok(found) =
    json.parse(body, decode.at(["templates"], decode.list(template)))
  found
}

fn missing(context: Context, scope: String) -> List(#(String, List(String))) {
  offered(context, [#("scope", scope)])
  |> list.map(fn(template) { #(template.name, template.missing) })
}

/// Saves the text as the first version of this agent and gives what the hub says
/// about that version.
fn draft(skills: Skills, name: String, text: String) -> String {
  let at = "/" <> name <> "/versions/1"
  let file =
    json.object([
      #("path", json.string("AGENT.md")),
      #("text", json.string(text)),
    ])
  let assert #(200, _) =
    skill_support.call(Put, at, skills.team)
    |> skill_support.with_json([#("files", json.preprocessed_array([file]))])
    |> support.send(skills.context, _)
  let assert #(200, shown) =
    support.send(skills.context, skill_support.call(Get, at, skills.team))
  shown
}

pub fn each_template_passes_the_check_of_a_draft_test() -> Nil {
  use skills <- skill_support.with_skills
  let names =
    list.map(agent_templates.all(), fn(template) {
      let name = support.fresh(template.name)
      let assert Ok(found) =
        offered(skills.context, [#("scope", skills.team), #("name", name)])
        |> list.find(fn(one) { one.name == template.name })
      assert found.text == agent_templates.text(template, name)
      let shown = draft(skills, name, found.text)
      assert string.contains(shown, "\"findings\":[]")
      name
    })
  assert list.length(names) >= 3

  // A draft is not in use: it waits for the usual review.
  let assert "team/" <> team = skills.team
  let assert #(200, usable) =
    simulate.request(Get, "/api/v1/written-agents")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> request.set_query([#("team", team)])
    |> support.send(skills.context, _)
  list.each(names, fn(name) {
    assert !string.contains(usable, name)
  })

  // Under its own name, and as the check reads it too.
  list.each(offered(skills.context, [#("scope", skills.team)]), fn(one) {
    assert string.starts_with(one.text, "---\nname: " <> one.name <> "\n")
  })
}

pub fn a_template_says_which_tools_are_not_here_test() -> Nil {
  use skills <- skill_support.with_skills
  let servers = ["monitoring/*", "tracker/*"]
  // No sandboxes and no server of those names.
  assert missing(skills.context, skills.team)
    == [
      #("coder", ["sandbox"]),
      #("on-call", ["sandbox", ..servers]),
      #("planner", ["sandbox", "split_task"]),
    ]
  let with_sandboxes = support.with_sandboxes(skills.context)
  assert missing(with_sandboxes, skills.team)
    == [#("coder", []), #("on-call", servers), #("planner", [])]
  // A personal conversation splits no work.
  assert missing(with_sandboxes, skill_support.mine)
    == [#("coder", []), #("on-call", servers), #("planner", ["split_task"])]
}

pub fn a_server_counts_as_there_when_it_has_a_tool_test() -> Nil {
  let assert [template, ..] = agent_templates.all()
  let template =
    agent_templates.Template(..template, tools: [
      "send", "tracker/*", "tracker/create", "trackers/*",
    ])
  assert agent_templates.missing(template, ["send", "tracker/list"])
    == ["tracker/create", "trackers/*"]
}
