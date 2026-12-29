import exception
import gleam/dynamic/decode
import gleam/http.{Get, Put}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/api_session_support.{type Browser} as session
import hub/company_people
import hub/context.{type Context}
import hub/mcp/tools_support
import hub/support
import hub/wiki_feed
import hub/wiki_mcp_support
import hub/wiki_sync
import mcp_hub
import rights
import wiki
import wisp/simulate

const endpoint = "/api/v1/wiki/sources"

fn read(context: Context, browser: Browser, team: String) -> #(Int, String) {
  support.send(context, session.ask(browser, Get, endpoint <> "?team=" <> team))
}

fn configure(
  context: Context,
  browser: Browser,
  team: String,
  server: String,
  kind: String,
  minutes: Int,
) -> Int {
  let request =
    session.ask(browser, Put, endpoint)
    |> session.with_key(browser.form_key)
    |> simulate.json_body(
      json.object([
        #("team", json.string(team)),
        #("server", json.string(server)),
        #("kind", json.string(kind)),
        #("minutes", json.int(minutes)),
      ]),
    )
  support.send(context, request).0
}

fn enabled(context: Context, team: String, run: fn() -> Nil) -> Nil {
  let set = fn(on) {
    list.each(["installation", "team/" <> team], fn(scope) {
      let assert Ok(Nil) = wiki.switch(context.database, scope, on)
    })
  }
  set(True)
  use <- exception.defer(fn() { set(False) })
  run()
}

pub fn team_sources_need_both_switches_and_a_lead_to_manage_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let #(hub, member, id) =
    session.company(support.hub(database, None), "Member")
  let team = company_people.team_of(database, admin, id)
  use <- enabled(hub, team)
  let assert #(200, result) = read(hub, member, team)
  assert string.contains(result, "\"may_manage\":false")
  assert configure(hub, member, team, "tracker", "tracker", 5) == 403
  company_people.lead(database, admin, team, id)
  assert configure(hub, member, team, "http://example.com", "tracker", 5) == 422
  assert configure(hub, member, team, "unknown", "tracker", 5) == 422
  list.each(["installation", "team/" <> team], fn(scope) {
    let assert Ok(Nil) = wiki.switch(database, scope, False)
    assert read(hub, member, team).0 == 404
    assert configure(hub, member, team, "tracker", "tracker", 0) == 404
    let assert Ok(Nil) = wiki.switch(database, scope, True)
  })
}

pub fn continuation_requires_another_readable_page_test() -> Nil {
  use tools <- tools_support.hub(tools_support.Works)
  use admin <- company_people.with_administrator(tools.database)
  let #(context, lead, owner) = session.company(tools.context, "Lead")
  let #(context, reader, id) = session.company(context, "Reader")
  let team = company_people.team_of(tools.database, admin, id)
  company_people.lead(tools.database, admin, team, owner)
  use <- enabled(context, team)
  let #(hub, mode) =
    wiki_feed.start(tools_support.Hub(..tools, context:), owner)
  let connect = wiki_mcp_support.connect(hub, tools.server, _, "team/" <> team)
  connect(owner)
  let collect = fn(kind) {
    assert configure(hub, lead, team, tools.server, kind, 5) == 204
    let assert Ok(_) = wiki_sync.pass(hub)
    Nil
  }
  let listing = fn(after) {
    let query = "?team=" <> team <> "&after=" <> int.to_string(after)
    let assert #(200, body) =
      support.send(hub, session.ask(reader, Get, endpoint <> query))
    let assert Ok(result) =
      json.parse(body, {
        use titles <- decode.field(
          "pages",
          decode.list(decode.at(["title"], decode.string)),
        )
        use next <- decode.field("next", decode.int)
        decode.success(#(titles, next))
      })
    result
  }
  let empty = listing(0)
  assert empty == #([], 0)
  mode(wiki_feed.ElevenTickets)
  collect("tracker")
  assert listing(0) == empty
  connect(id)
  mode(wiki_feed.Deny)
  assert listing(0) == empty
  mode(wiki_feed.Permit)
  let #(first, next) = listing(0)
  assert first
    == list.index_map(list.repeat(Nil, 10), fn(_, i) {
      "tracker-" <> int.to_string(i + 1)
    })
  assert next > 0
  assert listing(next) == #(["tracker-11"], 0)
  mode(wiki_feed.FirstTen)
  assert listing(0) == #(first, 0)
  mode(wiki_feed.Deny)
  assert listing(0) == empty
  assert listing(next) == empty
  mode(wiki_feed.OnlyDocument)
  collect("document")
  assert listing(0) == #(["Private document"], 0)
}

pub fn live_reader_access_and_incremental_collection_test() -> Nil {
  use tools <- tools_support.hub(tools_support.Works)
  use admin <- company_people.with_administrator(tools.database)
  let #(context, lead, owner) = session.company(tools.context, "Lead")
  let #(context, reader, id) = session.company(context, "Reader")
  let team = company_people.team_of(tools.database, admin, id)
  let scope = "team/" <> team
  company_people.lead(tools.database, admin, team, owner)
  use <- enabled(context, team)
  let #(hub, mode) =
    wiki_feed.start(tools_support.Hub(..tools, context:), owner)
  let server = tools.server
  wiki_mcp_support.connect(hub, server, owner, scope)
  let schedule = fn(kind, minutes) {
    assert configure(hub, lead, team, server, kind, minutes) == 204
    let assert Ok(_) = wiki_sync.pass(hub)
    Nil
  }
  let visible = fn() {
    let assert #(200, body) = read(hub, reader, team)
    body
  }
  let absent = fn() {
    let body = visible()
    assert !string.contains(body, "Private")
    assert !string.contains(body, "example.org")
    assert !string.contains(body, "provider-secret")
  }
  let kinds = ["tracker", "document", "repository"]
  list.each(kinds, schedule(_, 5))
  absent()
  wiki_mcp_support.connect(hub, server, id, scope)
  let first = visible()
  list.each(kinds, fn(kind) {
    assert string.contains(first, kind <> " revision a+=/")
    assert string.contains(first, "https://example.org/" <> kind)
  })
  list.each(
    [wiki_feed.Deny, wiki_feed.WrongVersion, wiki_feed.AccessError],
    fn(state) {
      mode(state)
      absent()
    },
  )
  mode(wiki_feed.Permit)
  list.each(["tracker", "document"], fn(kind) {
    schedule(kind, 6)
    assert string.contains(visible(), kind <> " revision b:2")
    schedule(kind, 7)
    let page = visible()
    assert string.contains(page, kind <> " revision c:3")
    assert !string.contains(page, kind <> " revision b:2")
  })
  let search =
    session.ask(reader, Get, "/api/v1/wiki/pages?team=" <> team <> "&q=Private")
  let assert #(200, pages) = support.send(hub, search)
  assert !string.contains(pages, "Private")
  let last = fn(body) {
    let assert Ok(statuses) =
      json.parse(
        body,
        decode.at(
          ["sources"],
          decode.list(decode.at(["last_success"], decode.string)),
        ),
      )
    statuses
  }
  let before = last(visible())
  assert list.all(before, fn(at) { at != "" })
  mode(wiki_feed.ChangesError)
  schedule("tracker", 8)
  let failed = visible()
  assert last(failed) == before
  assert string.contains(failed, "sync_failed")
  assert string.contains(failed, "tracker revision c:3")
  assert !string.contains(failed, "provider-secret")
  mode(wiki_feed.Permit)
  schedule("tracker", 9)
  let gone = visible()
  assert !string.contains(gone, "Private tracker")
  assert !string.contains(gone, "sync_failed")
  assert string.contains(gone, "Private document")
  let assert Ok(Nil) =
    rights.remove_person(
      rights.postgres(hub.database),
      member: owner,
      by: admin,
    )
  assert configure(hub, lead, team, server, "document", 0) == 404
  let assert Ok(_) =
    mcp_hub.switch_server(
      mcp_hub.catalog(hub.database),
      "company",
      server,
      mcp_hub.off,
      "local",
    )
  absent()
  let assert Ok(_) =
    rights.remove_person(rights.postgres(hub.database), member: id, by: admin)
  assert read(hub, reader, team).0 == 404
}
