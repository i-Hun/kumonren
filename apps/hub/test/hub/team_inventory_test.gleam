import exception
import gleam/http.{Delete, Get, Put}
import gleam/http/request
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/agent_support
import hub/api_session_support as session
import hub/company_people
import hub/context.{type Context}
import hub/openapi
import hub/skill_support
import hub/support
import pog
import skill_hub
import wiki
import wiki_page
import wisp/simulate

type World {
  World(
    hub: Context,
    member: session.Browser,
    outsider: session.Browser,
    person: String,
    team: String,
    other: String,
  )
}

fn world(run: fn(World) -> Nil) -> Nil {
  use db <- support.with_database
  use admin <- company_people.with_administrator(db)
  let hub = support.hub(db, None)
  let #(hub, member, person) = session.company(hub, "Member")
  let #(_, outsider, _) = session.company(hub, "Outsider")
  let team = company_people.team_of(db, admin, person)
  let other = company_people.team_of(db, admin, person)
  company_people.lead(db, admin, team, person)
  run(World(hub, member, outsider, person, team, other))
}

pub fn team_skill_inventory_excludes_shares_and_defaults_without_losing_owned_agents_test() -> Nil {
  use world <- world
  let db = world.hub.database
  let team = "team/" <> world.team
  let other = "team/" <> world.other
  let prefix = support.fresh("inventory")
  let skill = prefix <> "-skill"
  let agent = prefix <> "-agent"
  let shared = prefix <> "-shared"
  let personal = prefix <> "-personal"
  let default = prefix <> "-company"
  let mine = "personal/" <> world.person
  skill_support.published_by_others(db, team, skill)
  agent_support.publish(db, team, agent, 1, "", "Reconcile invoices.")
  skill_support.published_by_others(db, other, shared)
  skill_support.published_by_others(db, mine, personal)
  skill_support.published_by_others(db, "company", default)
  let assert Ok(_) =
    skill_hub.change_access(
      skill_hub.postgres(db),
      scopes: [other],
      scope: other,
      name: shared,
      with: team,
      grant: skill_hub.given,
      seen: 0,
      person: "other",
    )
  let ask = fn(browser, query) {
    session.ask(browser, Get, "/api/v1/skills")
    |> request.set_query([#("words", prefix), ..query])
    |> support.send(world.hub, _)
  }
  let assert #(200, scoped) = ask(world.member, [#("team", world.team)])
  let owned = [#(agent, True), #(skill, False)]
  assert cards(scoped, "in_use") == owned
  assert cards(scoped, "written") == owned
  let assert #(200, member_only) = ask(world.member, [#("team", world.other)])
  assert cards(member_only, "in_use") == [#(shared, False)]
  assert cards(member_only, "written") == [#(shared, False)]
  let assert #(200, legacy) = ask(world.member, [])
  assert cards(legacy, "in_use")
    == [
      #(agent, True),
      #(default, False),
      #(personal, False),
      #(shared, False),
      #(skill, False),
    ]
  let assert #(404, hidden) = ask(world.outsider, [#("team", world.team)])
  assert support.text_of(hidden, "error") == "unknown_team"
}

fn cards(body: String, group: String) -> List(#(String, Bool)) {
  let assert openapi.Array(cards) = openapi.at(openapi.parse(body), [group])
  cards
  |> list.map(fn(card) {
    let assert openapi.Text(name) = openapi.at(card, ["name"])
    let assert openapi.Flag(agent) = openapi.at(card, ["agent"])
    #(name, agent)
  })
  |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
}

pub fn team_wiki_index_and_detail_never_cross_the_requested_scope_test() -> Nil {
  use world <- world
  let db = world.hub.database
  let first = "team/" <> world.team
  let second = "team/" <> world.other
  let personal = "personal/" <> world.person
  let switches = ["installation", first, second, personal]
  list.each(switches, fn(scope) {
    let assert Ok(Nil) = wiki.switch(db, scope, True)
  })
  use <- exception.defer(fn() {
    list.each(switches, fn(scope) {
      let assert Ok(Nil) = wiki.switch(db, scope, False)
    })
  })
  let a = page(db, world.person, first)
  let b = page(db, world.person, second)
  let own = page(db, world.person, personal)
  let ask = fn(browser, method, id, team) {
    let request = session.ask(browser, method, "/api/v1/wiki/pages" <> id)
    let request = case team {
      Some(slug) -> request.set_query(request, [#("team", slug)])
      None -> request
    }
    request
    |> session.with_key(browser.form_key)
    |> simulate.json_body(
      json.object([
        #("seen", json.int(1)),
        #("title", json.string("Updated")),
        #("statements", json.preprocessed_array([])),
      ]),
    )
    |> support.send(world.hub, _)
  }
  let assert #(200, index) = ask(world.member, Get, "", Some(world.team))
  assert wiki_ids(index) == [a]
  let assert #(200, legacy) = ask(world.member, Get, "", None)
  assert wiki_ids(legacy) == [own]
  assert ask(world.outsider, Get, "", Some(world.team)).0 == 404
  assert ask(world.outsider, Get, "/" <> a, Some(world.team)).0 == 404
  assert ask(world.member, Get, "/" <> b, Some(world.other)).0 == 200
  assert ask(world.member, Delete, "/" <> b, Some(world.other)).0 == 403
  assert ask(world.member, Get, "/" <> b, None).0 == 200
  assert ask(world.member, Get, "/" <> own, None).0 == 200
  list.each([Get, Put, Delete], fn(method) {
    let assert #(404, wrong_team) =
      ask(world.member, method, "/" <> a, Some(world.other))
    assert support.text_of(wrong_team, "error") == "unknown_page"
    let assert #(404, wrong_kind) =
      ask(world.member, method, "/" <> own, Some(world.team))
    assert support.text_of(wrong_kind, "error") == "unknown_page"
  })
  assert ask(world.member, Put, "/" <> a, Some(world.team)).0 == 204
  assert ask(world.member, Delete, "/" <> a, Some(world.team)).0 == 204
}

fn page(db: pog.Connection, person: String, scope: String) -> String {
  let assert Ok(id) =
    wiki.create(
      db,
      wiki.Subject(scope, wiki_page.Project, "", "Status"),
      [],
      person,
    )
  id
}

fn wiki_ids(body: String) -> List(String) {
  let assert openapi.Array(pages) = openapi.at(openapi.parse(body), ["pages"])
  list.map(pages, fn(page) {
    let assert openapi.Text(id) = openapi.at(page, ["id"])
    id
  })
}
