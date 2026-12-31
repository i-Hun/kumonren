//// Reads of what belongs to a team or a key: whom the log names, which
//// conversation, and whether the lead of the team finds them.

import audit
import gleam/dict
import gleam/http.{type Method, Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/access
import hub/action_log_support as log
import hub/api_session_support.{type Browser} as session
import hub/company_people
import hub/context.{type Context}
import hub/key_support
import hub/skill_support
import hub/support
import people
import read_log
import storage
import wisp
import wisp/simulate

/// The targets and the entries of what was read since `mark`.
fn reads(context: Context, mark: Int) -> List(audit.Action) {
  log.after(context.database, mark)
  |> log.named(read_log.name)
  |> list.map(fn(entry) { entry.action })
}

fn get(context: Context, browser: Browser, path: String) -> Int {
  session.answer(context, session.ask(browser, Get, "/api/v1/" <> path)).status
}

fn send(
  context: Context,
  browser: Browser,
  method: Method,
  path: String,
  body: List(#(String, json.Json)),
) -> #(Int, String) {
  let answer =
    simulate.request(method, "/api/v1/" <> path)
    |> simulate.json_body(json.object(body))
    |> session.with_cookie(browser.cookie)
    |> session.with_key(browser.form_key)
    |> session.answer(context, _)
  #(answer.status, simulate.read_body(answer))
}

pub fn a_key_reads_its_own_conversation_and_not_a_namesake_test() -> Nil {
  use database <- support.with_database
  let hub = support.hub(database, None)
  support.drain(hub)
  let ann = company_people.someone(database, "Ann")
  let _ = access.open_conversation(hub, ann, "mine", fn(_) { wisp.ok() })
  let assert Ok(hers) = hub.conversations.find(ann.id, "mine")
  let key = key_support.key(hub, ann.id)
  let _ = key_support.asked(hub, key, "mine")
  let id = key_support.session(hub, key, ann.id, "mine")
  assert id != hers
  let mark = log.mark(database)
  assert key_support.read(hub, key, "sessions/mine").0 == 200
  assert key_support.read(hub, key, "sessions/mine").0 == 200
  let assert [read] = reads(hub, mark)
  assert read.actor == audit.Person(ann.id)
  assert read.target == "sessions/" <> id
  assert read.facts == dict.from_list([#("key_id", audit.Code(key.id))])
  key_support.revoke(hub, key)
}

pub fn a_lead_who_opens_a_conversation_of_a_key_names_it_test() -> Nil {
  use database <- support.with_database
  let hub = support.hub(database, None) |> support.with_sandboxes
  support.drain(hub)
  use admin <- company_people.with_administrator(database)
  let #(context, browser, lead) = session.company(hub, "Lea")
  let team = company_people.team_of(database, admin, lead)
  company_people.lead(database, admin, team, lead)
  let key = key_support.team_key(hub, admin, team)
  let root = "teams/" <> team <> "/sessions/"
  let _ = key_support.asked_in(hub, key, root <> "orders")
  let name = key_support.full(key, "orders")
  let assert Ok(id) = hub.conversations.find_team(key.principal, team, name)
  let of_team = #("team", audit.Code("team/" <> team))

  let mark = log.mark(database)
  assert key_support.read(hub, key, root <> "orders").0 == 200
  let assert [read] = reads(hub, mark)
  assert read.actor == audit.Person(key.principal)
  assert read.target == "sessions/" <> id
  assert read.facts
    == dict.from_list([of_team, #("key_id", audit.Code(key.id))])

  let mark = log.mark(database)
  assert get(context, browser, root <> name <> "/files") == 200
  let assert [read] = reads(hub, mark)
  assert read.actor == audit.Person(lead)
  assert read.on_behalf_of == Some(key.principal)
  assert read.target == "sessions/" <> id <> "/files"
  assert read.facts == dict.from_list([of_team])
  key_support.revoke(hub, key)
}

/// A lead finds every read of the data of the team in the log and in the file,
/// and not what the reader has for themselves.
pub fn the_log_of_a_team_holds_the_reads_of_its_data_test() -> Nil {
  use database <- support.with_database
  let hub = support.hub(database, None) |> support.with_sandboxes
  use admin <- company_people.with_administrator(database)
  let #(context, browser, lead) = session.company(hub, "Lena")
  let team = company_people.team_of(database, admin, lead)
  company_people.lead(database, admin, team, lead)
  let other = company_people.team_of(database, admin, lead)
  let of_team = "teams/" <> team
  let assert Ok(person) = people.find_person(hub.people, person_id: lead)
  let _ =
    access.open_team_conversation(hub, person, team, "work", fn(_) { wisp.ok() })
  let assert Ok(id) = hub.conversations.find_team(lead, team, "work")
  let own = ["board", "memories", "triggers", "sessions"]
  list.each(
    [
      of_team <> "/board",
      of_team <> "/memories",
      of_team <> "/sessions/work/files",
      "sessions?team=" <> team,
      "triggers?team=" <> team,
      "teams/" <> other <> "/memories",
      "sessions?team=" <> other,
      ..own
    ],
    fn(path) {
      assert get(context, browser, path) == 200 as path
    },
  )
  let search = [#("query", json.string("words")), #("team", json.string(team))]
  assert send(context, browser, Post, "memories/search", search).0 == 200
  list.each(["", "&format=jsonl"], fn(format) {
    let answer =
      session.ask(
        browser,
        Get,
        "/api/v1/audit?action=data.read&team=" <> team <> format,
      )
      |> session.answer(context, _)
    assert answer.status == 200
    let body = simulate.read_body(answer)
    list.each(
      [
        of_team <> "/board",
        of_team <> "/memories",
        "sessions/" <> id <> "/files",
        "sessions",
        "triggers",
        "memories/search",
      ],
      fn(target) {
        let word = "\"target\":\"" <> target <> "\""
        assert list.length(string.split(body, word)) == 2 as target
      },
    )
    assert !string.contains(body, "team/" <> other)
    assert !string.contains(body, "\"target\":\"board\"")
  })
}

pub fn proposals_and_schedules_are_private_too_test() -> Nil {
  use database <- support.with_database
  let hub = support.hub(database, None) |> support.with_sandboxes
  use admin <- company_people.with_administrator(database)
  let #(context, browser, lead) = session.company(hub, "Pia")
  let team = company_people.team_of(database, admin, lead)
  company_people.lead(database, admin, team, lead)
  let scope = "team/" <> team
  let name = support.fresh("s")
  let own = "personal/" <> lead
  let send = fn(method, path, body) {
    send(context, browser, method, path, body)
  }
  let _ = skill_support.published_by_others(database, scope, name)
  let id = support.fresh("p")
  let file =
    json.object([
      #("path", json.string("SKILL.md")),
      #("text", json.string(skill_support.instructions(name, "Some words."))),
    ])
  let assert #(200, _) =
    send(Put, "skill-proposals/" <> id, [
      #("scope", json.string(scope)),
      #("name", json.string(name)),
      #("from", json.string(own)),
      #("base", json.int(1)),
      #("files", json.preprocessed_array([file])),
      #("note", json.string("Please take it.")),
    ])
  let assert #(200, made) =
    send(Post, "triggers", [
      #("name", json.string("daily")),
      #("prompt", json.string("Say what is new.")),
      #("team", json.string(team)),
      #("cron", json.string("0 9 * * *")),
      #("zone", json.string("UTC")),
    ])
  let trigger = support.text_of(made, "id")
  let mark = log.mark(database)
  let paths = [
    "skills/" <> name,
    "skill-proposals",
    "skill-proposals/" <> id,
    "triggers",
    "triggers/" <> trigger <> "/runs",
  ]
  list.each(paths, fn(path) {
    assert get(context, browser, path <> "?scope=" <> scope) == 200 as path
  })
  let found = reads(hub, mark)
  assert list.map(found, fn(read) { read.target }) == paths
  let of_team = dict.from_list([#("team", audit.Code(scope))])
  assert list.map(found, fn(read) { read.facts })
    == [of_team, dict.new(), of_team, dict.new(), of_team]
}

pub fn a_read_that_cannot_be_recorded_is_not_given_test() -> Nil {
  use database <- support.with_database
  let hub = support.hub(database, None)
  let #(context, browser, _) = session.company(hub, "Rae")
  let broken =
    context.Context(..context, record: fn(_) { Error(storage.Unavailable) })
  assert get(broken, browser, "instructions") == 503
  assert get(context, browser, "instructions") == 200
  // It is in the log now, so nothing has to be written.
  assert get(broken, browser, "instructions") == 200
}
