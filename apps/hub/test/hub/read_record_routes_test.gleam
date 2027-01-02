//// Every route of the API that reads is decided: it leaves a `data.read` entry,
//// or a list here says why not. A new route fails until somebody decides.

import audit
import gleam/dict
import gleam/http.{Get}
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/action_log_support as log
import hub/api_session_support as session
import hub/company_people
import hub/key_support
import hub/public_api
import hub/read_record
import hub/support
import read_log
import wiki
import wisp/simulate

/// Routes that leave an entry of another name.
const elsewhere = [
  #("audit", "audit.read"),
  #("people", "people.read"),
  #("people/{id}/sandbox", "sandbox.diagnostics"),
  #("sandbox", "sandbox.diagnostics"),
  #("sandbox-hosts", "sandbox.hosts.read"),
  #("spend/outcomes", "spend.read"),
  #("spend/report", "spend.read, for what is not one's own"),
  #("teams/{team}/members", "team.read"),
  #("turns/{turn_id}/events", "turn.read"),
  #("turns/{turn_id}/steps", "turn.read"),
]

/// Private routes for programs outside conversations, and who records them.
const by_handler = [#("keys/{id}/notifications", "webhook/api.read")]

/// Routes that show no content of a person.
const open = [
  #("agent-parts", "names that an agent can be given"),
  #("agent-quarantine", "state of an agent"),
  #("agent-templates", "comes with the platform"),
  #("agents", "teams and models to choose from"),
  #("approval-rules", "settings"),
  #("autonomy", "settings"),
  #("autonomy/delegation", "settings"),
  #("autonomy/waiting", "a number"),
  #("background", "settings"),
  #("board/checks", "choices for a new card"),
  #("board/model", "settings"),
  #("connections", "settings"),
  #("keys", "settings"),
  #("limits", "settings"),
  #("machines", "ids"),
  #("mattermost", "links to chats and whether one is held, without its text"),
  #("mcp-servers", "settings"),
  #("me", "the caller"),
  #("model-providers", "settings"),
  #("model-purposes", "settings"),
  #("sessions/{name}/autonomy", "settings"),
  #("setup", "settings"),
  #("setup/status", "settings"),
  #("shared-chats", "settings"),
  #("sign-in", "ways to sign in"),
  #("sign-in-settings", "settings"),
  #("skill-curator/archive", "list of skills"),
  #("skill-curator/scopes", "settings"),
  #("skill-curator/settings", "settings"),
  #("skill-curator/skills", "list of skills"),
  #("skill-imports", "list of skills"),
  #("skills", "list of skills"),
  #("skills/{name}/access", "settings"),
  #("spend", "numbers"),
  #("team-profiles", "settings"),
  #("teams", "names of teams"),
  #("teams/{team}/autonomy", "settings"),
  #("teams/{team}/board/checks", "choices for a new card"),
  #("teams/{team}/board/model", "settings"),
  #("teams/{team}/model-purposes", "settings"),
  #("teams/{team}/people", "names of colleagues to choose from"),
  #("teams/{team}/profile", "settings"),
  #("teams/{team}/sandbox-hosts", "settings"),
  #("thread-destinations", "settings"),
  #("version", "the installed version"),
  #("written-agents", "list of agents"),
]

pub fn every_route_that_reads_is_decided_test() -> Nil {
  let routes =
    list.filter(public_api.routes(), fn(route) { route.method == Get })
  let paths = list.map(routes, fn(route) { string.join(route.path, "/") })
  let excluded = list.append(elsewhere, open) |> list.map(fn(one) { one.0 })
  list.each(routes, fn(route) {
    let path = string.join(route.path, "/")
    let recorded =
      read_record.is_private(simulate.request(Get, "/api/v1/" <> path))
    // Exactly one of the two, or nobody has decided about this route.
    assert recorded != list.contains(excluded, path) as path
    // What makes the entry of a private route.
    let made = case route.run, route.path {
      public_api.Answer(_), _ -> True
      public_api.ForPrograms(_), ["sessions", ..]
      | public_api.ForPrograms(_), ["teams", _, "sessions", ..]
      -> True
      public_api.ForPrograms(_), _
      | public_api.AboutCaller(_), _
      | public_api.WithoutSession(_), _
      | public_api.Stream(_), _
      -> list.key_find(by_handler, path) != Error(Nil)
    }
    assert !recorded || made as path
  })
  // No line outlives its route.
  let named = list.append(excluded, list.map(by_handler, fn(one) { one.0 }))
  list.each(named, fn(path) {
    assert list.contains(paths, path) as path
  })
}

/// These show titles of conversations and pages, facts and stored sign-ins.
pub fn lists_with_words_of_a_person_are_recorded_test() -> Nil {
  use database <- support.with_database
  let hub = support.hub(database, None)
  let #(context, browser, ann) = session.company(hub, "Ann")
  let get = fn(path) {
    session.answer(context, session.ask(browser, Get, "/api/v1/" <> path))
  }
  let assert Ok(Nil) = wiki.switch(database, "personal/" <> ann, True)
  let mark = log.mark(database)
  let paths = ["wiki/settings", "wiki/sharing", "notifications"]
  list.each(["spend/report?by=conversation", ..paths], fn(path) {
    assert get(path).status == 200 as path
  })
  // Without conversations the report of one's own spend is numbers.
  assert get("spend/report?by=day").status == 200
  assert get("spend/report").status == 200
  let found =
    log.after(database, mark)
    |> log.named(read_log.name)
    |> list.map(fn(entry) { #(entry.action.actor, entry.action.target) })
  assert found
    == list.map(["spend/report", ..paths], fn(path) {
      #(audit.Person(ann), path)
    })
}

pub fn the_notices_of_a_key_are_recorded_for_its_team_test() -> Nil {
  use database <- support.with_database
  let hub = support.hub(database, None) |> support.with_sandboxes
  use admin <- company_people.with_administrator(database)
  let #(_, _, lead) = session.company(hub, "Lea")
  let team = company_people.team_of(database, admin, lead)
  let key = key_support.team_key(hub, admin, team)
  let path = "keys/" <> key.id <> "/notifications"
  let mark = log.mark(database)
  assert key_support.read(hub, key, path).0 == 200
  let assert [read] = log.after(database, mark) |> log.named(read_log.name)
  assert read.action.actor == audit.Person(key.principal)
  assert read.action.target == path
  assert read.action.facts
    == dict.from_list([
      #("team", audit.Code("team/" <> team)),
      #("key_id", audit.Code(key.id)),
    ])
  key_support.revoke(hub, key)
}
