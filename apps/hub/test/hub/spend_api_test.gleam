//// Who sees which spend, who changes a limit and who is warned.

import exception
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{type Method, Get, Put}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/action_log_support as log
import hub/api_session_support.{type Browser} as session
import hub/company_people
import hub/context.{type Context}
import hub/support
import pog
import rights
import usage
import wisp/simulate

type Signed {
  Signed(browser: Browser, id: String)
}

/// A team with a lead and a member, made by an administrator. The member asked
/// their own agent one question.
fn with_spend(
  run: fn(Context, pog.Connection, String, Signed, Signed, Signed, String) ->
    Nil,
) -> Nil {
  use database <- support.with_database
  use admin_id <- company_people.with_administrator(database)
  let provider =
    support.provider(process.new_subject(), support.model, fn() { Nil })
  let hub = support.hub(database, Some(provider))
  let #(context, lead, lead_id) = session.company(hub, "Lena Lead")
  let #(_, member, member_id) =
    session.company(context, support.fresh("Mike Member"))
  let #(_, stranger, stranger_id) = session.company(context, "Sam Stranger")
  let team = company_people.team_of(database, admin_id, member_id)
  company_people.lead(database, admin_id, team, lead_id)
  asks(context, member_id, "Plan the launch of " <> team)
  run(
    context,
    database,
    team,
    Signed(lead, lead_id),
    Signed(member, member_id),
    Signed(stranger, stranger_id),
    admin_id,
  )
}

/// One model request in a new conversation of the person.
fn asks(context: Context, person: String, question: String) -> Nil {
  let new_id = support.fresh("s")
  let assert Ok(id) = context.conversations.open(person, new_id, new_id)
  let assert Ok(_) = context.accept_message(id, "r-1", question, person)
  let #(_, claimed) = support.claim_until(context, question, 1000)
  let turn =
    support.Turn(
      id: support.text_of(claimed, "turn_id"),
      token: support.text_of(claimed, "token"),
      claim_key: "",
    )
  let assert #(200, _) =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      support.fresh("k"),
      support.model_body(support.model),
    )
  Nil
}

fn ask(
  context: Context,
  who: Signed,
  method: Method,
  path: String,
) -> #(Int, String) {
  let answer = session.answer(context, session.ask(who.browser, method, path))
  #(answer.status, simulate.read_body(answer))
}

fn get(context: Context, who: Signed, path: String) -> #(Int, String) {
  ask(context, who, Get, path)
}

/// What the rows of a report say, as `#(label, requests)`.
fn rows(context: Context, who: Signed, query: String) -> List(#(String, Int)) {
  let assert #(200, body) = get(context, who, "/api/v1/spend/report?" <> query)
  let row = {
    use label <- decode.field("label", decode.string)
    use requests <- decode.field("requests", decode.int)
    decode.success(#(label, requests))
  }
  let assert Ok(rows) = json.parse(body, decode.at(["rows"], decode.list(row)))
  rows
}

fn limit(
  context: Context,
  who: Signed,
  account: String,
  limit_micro: String,
) -> #(Int, String) {
  session.ask(who.browser, Put, "/api/v1/limits/" <> account)
  |> simulate.string_body("{\"limit_micro\":" <> limit_micro <> "}")
  |> simulate.header("content-type", "application/json")
  |> session.with_key(who.browser.form_key)
  |> support.send(context, _)
}

pub fn a_person_reads_their_own_spend_alone_test() -> Nil {
  use context, _db, team, lead, member, stranger, _ <- with_spend
  let question = "Plan the launch of " <> team
  assert rows(context, member, "by=conversation") == [#(question, 1)]
  assert rows(context, member, "by=model") == [#(support.model, 1)]
  let assert [#(_, 1)] = rows(context, member, "by=day")
  assert rows(context, stranger, "by=conversation") == []
  assert rows(context, lead, "by=conversation") == []
  // Nobody's conversations are read by somebody else.
  assert get(context, lead, report(team, "conversation")).0 == 422
  assert get(context, member, "/api/v1/spend/report?by=person").0 == 422
  assert get(context, member, "/api/v1/spend/report?scope=all").0 == 422
}

fn report(team: String, by: String) -> String {
  "/api/v1/spend/report?scope=team/" <> team <> "&by=" <> by
}

pub fn only_the_lead_and_an_administrator_read_a_team_test() -> Nil {
  use context, _db, team, lead, member, stranger, _ <- with_spend
  let hidden = #(404, "{\"error\":\"unknown_team\"}")
  assert get(context, member, report(team, "person")) == hidden
  assert get(context, stranger, report(team, "person")) == hidden
  assert get(context, stranger, report("no-such-team", "person")) == hidden
  let assert [#(name, 1)] =
    rows(context, lead, "scope=team/" <> team <> "&by=person")
  assert string.starts_with(name, "Mike Member")
  assert !string.contains(name, " (")
  let _ = company_people.someone(context.database, name)
  assert rows(context, lead, "scope=team/" <> team <> "&by=person")
    == [#(name <> " (" <> string.slice(member.id, 0, 8) <> ")", 1)]
  assert get(context, lead, "/api/v1/spend/report?scope=company&by=team")
    == #(403, "{\"error\":\"forbidden\"}")
}

pub fn only_editable_person_limits_always_show_the_short_id_test() -> Nil {
  use database <- support.with_database
  use first <- company_people.with_administrator(database)
  let name = support.fresh("Robin")
  let #(context, browser, id) =
    session.company(support.hub(database, None), name)
  let shown = fn(who) {
    let assert #(200, body) = get(context, who, "/api/v1/limits")
    let entry = {
      use id <- decode.field("id", decode.string)
      use name <- decode.field("name", decode.string)
      decode.success(#(id, name))
    }
    let assert Ok(limits) =
      json.parse(body, decode.at(["limits"], decode.list(entry)))
    list.key_find(limits, id)
  }
  assert shown(Signed(browser, id)) == Ok(name)
  use admin <- with_admin(context, database, first)
  assert shown(admin) == Ok(name <> " (" <> string.slice(id, 0, 8) <> ")")
}

pub fn only_an_administrator_changes_a_limit_test() -> Nil {
  use context, _db, team, lead, member, _, _ <- with_spend
  let forbidden = #(403, "{\"error\":\"forbidden\"}")
  assert limit(context, lead, "team/" <> team, "1000000") == forbidden
  assert limit(context, member, "person/" <> member.id, "null") == forbidden
  let assert #(200, seen) = get(context, lead, "/api/v1/limits")
  assert string.contains(seen, "\"may_change\":false")
  assert string.contains(seen, "\"id\":\"" <> team <> "\"")
  assert !string.contains(seen, member.id)
  let assert #(200, own) = get(context, member, "/api/v1/limits")
  assert string.contains(own, member.id)
  assert !string.contains(own, team)
}

/// Runs with a signed-in person who is one more administrator.
fn with_admin(
  context: Context,
  database: pog.Connection,
  first: String,
  run: fn(Signed) -> Nil,
) -> Nil {
  let #(_, browser, id) = session.company(context, "Ada Admin")
  let store = rights.postgres(database)
  let assert Ok(_) =
    rights.change_role(
      store,
      scope: "company",
      member: id,
      role: Some(rights.Lead),
      seen: 0,
      person: first,
    )
  use <- exception.defer(fn() {
    let assert Ok(Nil) =
      rights.remove_person(store, member: id, by: "installation")
  })
  run(Signed(browser, id))
}

pub fn a_limit_that_is_near_is_told_to_its_owner_test() -> Nil {
  use context, database, team, lead, member, stranger, first <- with_spend
  use admin <- with_admin(context, database, first)
  let warned = fn(who, warnings) {
    let assert #(200, body) = get(context, who, "/api/v1/spend")
    string.contains(body, "\"warnings\":" <> warnings <> "}")
  }
  let of_team = fn(state) {
    "[{\"limit\":\"team\",\"team\":\""
    <> team
    <> "\",\"period\":\"all\",\"state\":\""
    <> state
    <> "\"}]"
  }
  // One request of the member cost this much.
  let assert Ok(spent) =
    usage.account_spend(database, "person/" <> member.id, context.period)
  let used = spent.1 + spent.2
  assert used > 0
  assert limit(context, admin, "team/" <> team, int.to_string(used * 2)).0
    == 204
  assert warned(member, "[]")
  assert limit(context, admin, "team/" <> team, int.to_string(used * 5 / 4)).0
    == 204
  assert warned(member, of_team("near"))
  assert limit(context, admin, "team/" <> team, int.to_string(used)).0 == 204
  assert warned(member, of_team("reached"))
  assert warned(stranger, "[]")
  assert warned(lead, of_team("reached"))

  // The administrator reads everything, and the reading is recorded.
  let before = log.mark(database)
  let by_team = rows(context, admin, "scope=company&by=team")
  assert list.contains(by_team, #(team, 1))
  assert list.map(log.after(database, before), fn(entry) { entry.action.name })
    == ["spend.read"]
  assert limit(context, admin, "team/no-such-team", "1")
    == #(404, "{\"error\":\"unknown_team\"}")
  assert limit(context, admin, "person/nobody", "1")
    == #(404, "{\"error\":\"unknown_person\"}")
  assert limit(context, admin, "person/" <> member.id, "-1")
    == #(422, "{\"error\":\"invalid_limit\"}")
  assert limit(context, admin, "team/" <> team, "null").0 == 204
  assert warned(member, "[]")
}

/// Sets or removes the limit of one window.
fn window_limit(
  context: Context,
  who: Signed,
  account: String,
  body: String,
) -> #(Int, String) {
  session.ask(who.browser, Put, "/api/v1/limits/" <> account)
  |> simulate.string_body(body)
  |> simulate.header("content-type", "application/json")
  |> session.with_key(who.browser.form_key)
  |> support.send(context, _)
}

pub fn a_limit_of_a_day_is_set_apart_and_named_in_its_warning_test() -> Nil {
  use context, database, team, _, member, _, first <- with_spend
  use admin <- with_admin(context, database, first)
  let account = "team/" <> team
  assert window_limit(
      context,
      admin,
      account,
      "{\"limit_micro\":1,\"period\":\"week\"}",
    )
    == #(422, "{\"error\":\"invalid_body\"}")
  assert window_limit(
      context,
      admin,
      account,
      "{\"limit_micro\":1,\"period\":\"day\"}",
    ).0
    == 204
  let assert #(200, seen) = get(context, admin, "/api/v1/limits")
  let of_team = {
    use id <- decode.field("id", decode.string)
    use ever <- decode.field("limit_micro", decode.optional(decode.int))
    use day <- decode.subfield(
      ["day", "limit_micro"],
      decode.optional(decode.int),
    )
    use month <- decode.subfield(
      ["month", "limit_micro"],
      decode.optional(decode.int),
    )
    decode.success(#(id, ever, day, month))
  }
  let assert Ok(limits) =
    json.parse(seen, decode.at(["limits"], decode.list(of_team)))
  assert list.contains(limits, #(team, None, Some(1), None))
  let assert #(200, mine) = get(context, member, "/api/v1/spend")
  assert string.contains(
    mine,
    "{\"limit\":\"team\",\"team\":\""
      <> team
      <> "\",\"period\":\"day\",\"state\":\"reached\"}",
  )
  assert window_limit(
      context,
      admin,
      account,
      "{\"limit_micro\":null,\"period\":\"day\"}",
    ).0
    == 204
  let assert #(200, after) = get(context, member, "/api/v1/spend")
  assert string.contains(after, "\"warnings\":[]")
}

pub fn spend_is_shown_over_time_test() -> Nil {
  use context, _, _, _, member, _, _ <- with_spend
  let assert [#(day, 1)] = rows(context, member, "by=day")
  assert rows(context, member, "by=month") == [#(string.slice(day, 0, 7), 1)]
  assert rows(context, member, "by=day&since=" <> day) == [#(day, 1)]
  assert rows(context, member, "by=day&since=2999-01-01") == []
  let assert #(200, body) =
    get(context, member, "/api/v1/spend/report?by=month")
  assert string.contains(body, "\"input_tokens\":")
  list.each(["2026-02-30", "yesterday", "2026-1-1", ""], fn(since) {
    assert get(context, member, "/api/v1/spend/report?since=" <> since)
      == #(422, "{\"error\":\"invalid_since\"}")
  })
}
