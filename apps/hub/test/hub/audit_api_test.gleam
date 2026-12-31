//// The action log through the public API: who may read what, the filters, the
//// pages and the file.

import audit
import gleam/dict
import gleam/http.{Get}
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/duration
import gleam/time/timestamp
import hub/action_log_support as log
import hub/api_session_support.{type Browser} as session
import hub/company_people
import hub/context.{type Context}
import hub/launcher_setting
import hub/openapi.{type Value, Text}
import hub/support
import people
import wisp/simulate

const forbidden = #(403, "{\"error\":\"forbidden\"}")

const unknown_team = #(404, "{\"error\":\"unknown_team\"}")

type Signed {
  Signed(browser: Browser, id: String)
}

type Company {
  Company(
    context: Context,
    admin: Signed,
    lead: Signed,
    member: Signed,
    team: String,
  )
}

/// A company with its administrator, and a team with a lead and a member.
fn with_company(run: fn(Company) -> Nil) -> Nil {
  use database <- support.with_database
  // A conversation with a team needs sandboxes; none is started here.
  let hub =
    context.Context(
      ..support.hub(database, None),
      sandbox: Some(context.Sandbox(
        url: "http://launcher",
        name_of: fn(id) { id },
        key: fn(_) { "key" },
        offered: launcher_setting.nothing(),
      )),
    )
  let #(context, admin, boss) = session.company(hub, "Ada Admin")
  use <- company_people.appointed(database, boss)
  let #(_, lead, lead_id) = session.company(context, "Lena Lead")
  let #(_, member, member_id) = session.company(context, "Mike Member")
  let team = company_people.team_of(database, boss, member_id)
  company_people.lead(database, boss, team, lead_id)
  run(Company(
    context:,
    admin: Signed(admin, boss),
    lead: Signed(lead, lead_id),
    member: Signed(member, member_id),
    team:,
  ))
}

fn read(context: Context, who: Signed, query: String) -> #(Int, String) {
  openapi.call(
    context,
    openapi.documented(Get, "/api/v1/audit"),
    session.ask(who.browser, Get, "/api/v1/audit" <> query),
  )
}

fn entries(context: Context, who: Signed, query: String) -> List(Value) {
  let #(status, body) = read(context, who, query)
  assert status == 200 as body
  let assert Some(entries) =
    openapi.items(openapi.at(openapi.parse(body), ["entries"]))
  entries
}

fn targets(entries: List(Value)) -> List(String) {
  list.map(entries, fn(entry) {
    let assert Text(target) = openapi.at(entry, ["target"])
    target
  })
}

fn record(
  context: Context,
  actor: audit.Actor,
  name: String,
  target: String,
  facts: List(#(String, audit.Fact)),
) -> Nil {
  let assert Ok(Nil) =
    audit.record_action(
      context.database,
      audit.Action(
        actor:,
        on_behalf_of: None,
        name:,
        target:,
        outcome: audit.Done,
        facts: dict.from_list(facts),
      ),
    )
  Nil
}

fn fresh(prefix: String) -> String {
  prefix <> int.to_string(int.random(1_000_000_000))
}

/// The id of the turn that the message opens in this conversation.
fn say(context: Context, who: Signed, conversation: String) -> String {
  let request =
    support.post(conversation <> "/messages", "", fresh("key-"), [
      #("text", json.string("Hello")),
    ])
    |> session.with_cookie(who.browser.cookie)
    |> session.with_key(who.browser.form_key)
  let #(status, body) = support.send(context, request)
  assert status < 300 as body
  let answer =
    session.answer(context, session.ask(who.browser, Get, conversation))
  let assert Some([message]) =
    openapi.items(
      openapi.at(openapi.parse(simulate.read_body(answer)), ["messages"]),
    )
  let assert Text(id) = openapi.at(message, ["turn", "turn_id"])
  id
}

pub fn only_an_administrator_and_a_lead_of_the_team_read_test() -> Nil {
  use company <- with_company
  let Company(context:, admin:, lead:, member:, team:) = company
  let start = log.mark(context.database)
  let of_team = "?team=" <> team
  assert read(context, member, "") == forbidden
  assert read(context, member, of_team) == forbidden
  assert read(context, lead, "") == forbidden
  assert read(context, lead, "?team=nobody-has-this") == unknown_team
  assert read(context, admin, "?team=nobody-has-this") == unknown_team
  assert { read(context, lead, of_team) }.0 == 200
  assert { read(context, admin, of_team) }.0 == 200
  assert { read(context, admin, "") }.0 == 200
  // Every refusal and every reading is in the log.
  let readings =
    log.named(log.after(context.database, start), "audit.read")
    |> list.map(fn(entry) {
      #(entry.action.actor, entry.action.target, entry.action.outcome)
    })
  let by = fn(who: Signed) { audit.Person(who.id) }
  assert readings
    == [
      #(by(member), "company", audit.Denied),
      #(by(member), "team/" <> team, audit.Denied),
      #(by(lead), "company", audit.Denied),
      #(by(lead), "team", audit.Denied),
      #(by(admin), "team", audit.Denied),
      #(by(lead), "team/" <> team, audit.Allowed),
      #(by(admin), "team/" <> team, audit.Allowed),
      #(by(admin), "company", audit.Allowed),
    ]
}

pub fn a_request_without_a_session_reads_nothing_test() -> Nil {
  use company <- with_company
  let answer =
    session.answer(company.context, simulate.request(Get, "/api/v1/audit"))
  assert answer.status == 401
}

/// A lead gets what is of their team and nothing else: not what a member did
/// for themselves and not what another team did.
pub fn a_lead_reads_only_what_is_of_their_team_test() -> Nil {
  use company <- with_company
  let Company(context:, admin:, lead:, member:, team:) = company
  let other = company_people.team_of(context.database, admin.id, member.id)
  let scope = "team/" <> team
  let person = audit.Person(member.id)
  let in_team =
    say(context, member, "/api/v1/teams/" <> team <> "/sessions/work")
  let own = say(context, member, "/api/v1/sessions/private")
  let elsewhere =
    say(context, member, "/api/v1/teams/" <> other <> "/sessions/work")
  let turn = fn(id) { [#("turn_id", audit.Code(id))] }
  let team_call = fresh("call/")
  let own_call = fresh("call/")
  let card = fresh("task/")
  let note = fresh("record/")
  record(context, person, "model.request", "turn/" <> in_team, turn(in_team))
  record(context, person, "send.started", team_call, turn(in_team))
  record(context, person, "task.claim", card, [#("board", audit.Code(scope))])
  record(context, person, "memory.added", note, [#("team", audit.Code(scope))])
  record(context, person, "registry.published", scope, [])
  record(context, person, "model.request", "turn/" <> own, turn(own))
  record(context, person, "send.started", own_call, turn(own))
  record(
    context,
    person,
    "model.request",
    "turn/" <> elsewhere,
    turn(elsewhere),
  )
  record(context, person, "registry.published", "team/" <> other, [])
  let seen =
    entries(context, lead, "?limit=200&team=" <> team)
    |> targets
  list.each(["turn/" <> in_team, team_call, card, note, scope], fn(target) {
    assert list.contains(seen, target) as target
  })
  list.each(
    ["turn/" <> own, own_call, "turn/" <> elsewhere, "team/" <> other],
    fn(target) {
      assert !list.contains(seen, target) as target
    },
  )
  // The entry of a stream names only its turn.
  let assert Ok(reader) = people.find_person(context.people, member.id)
  list.each([in_team, own, elsewhere], fn(id) {
    let assert Ok(Some(_)) = support.may_open_stream(context, reader, id)
  })
  let streams = entries(context, lead, "?action=turn.read&team=" <> team)
  assert targets(streams) == ["turn/" <> in_team]
}

pub fn a_lead_reads_what_was_done_to_the_keys_of_the_team_test() -> Nil {
  use company <- with_company
  let Company(context:, admin:, lead:, team:, ..) = company
  let request =
    support.post("/api/v1/teams/" <> team <> "/keys", "", fresh("key-"), [
      #("name", json.string("builds")),
      #("days", json.int(1)),
      #("limit_micro", json.int(1000)),
    ])
    |> session.with_cookie(admin.browser.cookie)
    |> session.with_key(admin.browser.form_key)
  let #(status, body) = support.send(context, request)
  assert status == 200 as body
  let made =
    entries(context, lead, "?action=key.created&team=" <> team)
    |> targets
  assert list.length(made) == 1
}

pub fn the_filters_and_the_pages_test() -> Nil {
  use company <- with_company
  let Company(context:, admin:, member:, ..) = company
  let someone = fresh("p")
  let name = fresh("thing.")
  let target = fn(number) { name <> "/" <> int.to_string(number) }
  let before = timestamp.system_time()
  list.each([1, 2, 3, 4, 5], fn(number) {
    record(context, audit.Person(someone), name, target(number), [])
  })
  let after = timestamp.add(timestamp.system_time(), duration.seconds(1))
  let time = fn(at) { timestamp.to_rfc3339(at, calendar.utc_offset) }
  let all = "?person=" <> someone <> "&action=" <> name
  assert targets(entries(context, admin, all))
    == list.map([5, 4, 3, 2, 1], target)
  let next = fn(query) {
    let assert #(200, body) = read(context, admin, query)
    openapi.at(openapi.parse(body), ["next"])
  }
  let assert openapi.Integer(first) = next(all <> "&limit=2")
  let second = all <> "&limit=2&before=" <> int.to_string(first)
  assert targets(entries(context, admin, second)) == list.map([3, 2], target)
  let assert openapi.Integer(last) = next(second)
  let third = all <> "&limit=2&before=" <> int.to_string(last)
  assert targets(entries(context, admin, third)) == [target(1)]
  assert next(third) == openapi.Null
  assert list.length(entries(context, admin, all <> "&from=" <> time(before)))
    == 5
  assert entries(context, admin, all <> "&from=" <> time(after)) == []
  assert entries(context, admin, all <> "&until=" <> time(before)) == []
  assert entries(context, admin, "?person=" <> member.id <> "&action=" <> name)
    == []
}

pub fn a_person_is_also_whom_something_was_done_for_test() -> Nil {
  use company <- with_company
  let Company(context:, admin:, ..) = company
  let someone = fresh("p")
  let target = fresh("turn/")
  let assert Ok(Nil) =
    audit.record_action(
      context.database,
      audit.Action(
        actor: audit.Engine,
        on_behalf_of: Some(someone),
        name: "engine.work",
        target:,
        outcome: audit.Allowed,
        facts: dict.new(),
      ),
    )
  assert targets(entries(context, admin, "?person=" <> someone)) == [target]
}

/// The person and the action of a reading are written only when the log knows
/// them: another text of a request never gets into it.
pub fn a_reading_keeps_no_text_that_the_log_does_not_have_test() -> Nil {
  use company <- with_company
  let Company(context:, admin:, ..) = company
  let secret = fresh("sk-secret-")
  let start = log.mark(context.database)
  assert entries(context, admin, "?person=" <> secret) == []
  assert entries(context, admin, "?action=" <> secret) == []
  assert entries(context, admin, "?team=&person=") != []
  assert !string.contains(
    string.inspect(log.after(context.database, start)),
    secret,
  )
}

pub fn a_file_holds_one_entry_in_a_line_test() -> Nil {
  use company <- with_company
  let Company(context:, admin:, ..) = company
  let name = fresh("thing.")
  list.each([1, 2, 3], fn(number) {
    record(context, audit.Installation, name, name <> "/1", [
      #("count", audit.Number(number)),
    ])
  })
  let ask = fn(query) {
    session.answer(
      context,
      session.ask(admin.browser, Get, "/api/v1/audit" <> query),
    )
  }
  let answer = ask("?format=jsonl&limit=2&action=" <> name)
  assert answer.status == 200
  assert response.get_header(answer, "content-type")
    == Ok("application/x-ndjson")
  assert response.get_header(answer, "content-disposition")
    == Ok("attachment; filename=\"audit.jsonl\"")
  let lines = fn(response) {
    simulate.read_body(response)
    |> string.split("\n")
    |> list.filter(fn(line) { line != "" })
    |> list.map(fn(line) { openapi.at(openapi.parse(line), ["facts", "count"]) })
  }
  assert lines(answer) == [openapi.Integer(3), openapi.Integer(2)]
  let assert Ok(next) = response.get_header(answer, "x-next-before")
  let rest = ask("?format=jsonl&action=" <> name <> "&before=" <> next)
  assert lines(rest) == [openapi.Integer(1)]
  assert result.is_error(response.get_header(rest, "x-next-before"))
}

pub fn a_field_that_is_no_good_is_named_test() -> Nil {
  use company <- with_company
  let Company(context:, admin:, ..) = company
  list.each(
    [
      #("team", "a%20b"),
      #("person", "a%00"),
      #("action", "a%20b"),
      #("from", "yesterday"),
      #("until", "2026-13-40T00:00:00Z"),
      #("before", "0"),
      #("limit", "-1"),
      #("format", "csv"),
    ],
    fn(bad) {
      assert read(context, admin, "?" <> bad.0 <> "=" <> bad.1)
        == #(422, "{\"error\":\"invalid_" <> bad.0 <> "\"}")
    },
  )
}
