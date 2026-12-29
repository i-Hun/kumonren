//// The calls of the operations on memory records: success and each error.

import gleam/erlang/process
import gleam/http.{type Method, Delete, Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/api_session_support
import hub/company_people
import hub/context.{type Context, Context}
import hub/hindsight_stub
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import memory
import people
import rights
import wisp.{type Request}
import wisp/simulate

/// The local user is a plain member of `team`. `theirs` is a record that
/// another member shared into it, `mine` one of the local user.
type Memories {
  Memories(context: Context, team: String, theirs: String, mine: String)
}

pub fn memory_operation(of: Operation) -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.hub(database, option.None)
  let team = company_people.team_of(database, admin, people.local_user.id)
  let other = company_people.someone(database, "Colleague").id
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "team/" <> team,
      member: other,
      role: Some(rights.Member),
      seen: 0,
      person: admin,
    )
  let store = memory.postgres(database)
  let original = support.fresh("m")
  let assert Ok(_) =
    memory.add(store, person: other, record_id: original, text: "Theirs.")
  let assert Ok(copy) =
    memory.share(
      store,
      person: other,
      record_id: original,
      team:,
      copy_id: support.fresh("m"),
    )
  let mine = support.fresh("m")
  let assert Ok(_) =
    memory.add(
      store,
      person: people.local_user.id,
      record_id: mine,
      text: "Mine.",
    )
  let memories = Memories(context, team, copy.record_id, mine)
  case of.method, of.path {
    Get, "/api/v1/memories" -> index(of, memories)
    Post, "/api/v1/memories" -> add(of, memories)
    Post, "/api/v1/memories/search" -> search(of, memories)
    Put, "/api/v1/memories/{id}" -> correct(of, memories)
    Delete, "/api/v1/memories/{id}" -> delete(of, memories)
    Post, "/api/v1/memories/{id}/share" -> share(of, memories)
    Get, "/api/v1/teams/{team}/memories" -> of_team(of, memories)
    Put, "/api/v1/teams/{team}/memories/{id}" -> correct_of_team(of, memories)
    Delete, "/api/v1/teams/{team}/memories/{id}" -> delete_of_team(of, memories)
    _, path -> panic as { "no calls test for " <> path }
  }
}

fn call(method: Method, path: String) -> Request {
  simulate.request(method, "/api/v1/" <> path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
}

fn with(request: Request, field: String, value: String) -> Request {
  simulate.json_body(request, json.object([#(field, json.string(value))]))
}

fn ask(
  memories: Memories,
  of: Operation,
  status: Int,
  request: Request,
) -> #(Int, String) {
  openapi_calls.expect(memories.context, of, status, request)
}

/// No token, a database that is away and one without tables.
fn failures(
  of: Operation,
  memories: Memories,
  request: Request,
) -> List(#(Int, String)) {
  let away = {
    use context <- broken.database_away(memories.context)
    openapi_calls.expect(context, of, 503, request)
  }
  let defect = {
    use context <- broken.database_defect(memories.context)
    openapi_calls.expect(context, of, 500, request)
  }
  [ask(memories, of, 401, openapi_calls.without_token(request)), away, defect]
}

/// The same for an operation that changes something: a browser also needs the
/// form key.
fn changing(
  of: Operation,
  memories: Memories,
  request: Request,
) -> List(#(Int, String)) {
  let without_key =
    api_session_support.without_form_key(memories.context, request)
  let refused = ask(memories, of, 403, without_key)
  assert refused.1 == "{\"error\":\"invalid_form_key\"}"
  [refused, ..failures(of, memories, request)]
}

/// The refusals of a body that every writing operation shares.
fn bad_bodies(
  of: Operation,
  memories: Memories,
  request: Request,
  field: String,
) -> List(#(Int, String)) {
  [
    ask(memories, of, 400, openapi_calls.raw(request, "{")),
    ask(memories, of, 413, with(request, field, string.repeat("a", 9_000_000))),
    ask(memories, of, 415, simulate.string_body(request, "Hello")),
    ask(memories, of, 422, with(request, "other", "x")),
  ]
}

fn index(of: Operation, memories: Memories) -> Nil {
  let assert Ok(_) =
    memory.remember(
      memory.postgres(memories.context.database),
      person: people.local_user.id,
      record_id: support.fresh("m"),
      turn_id: support.fresh("turn"),
      text: "Written by the agent.",
    )
  let request = call(Get, "memories")
  let shown = ask(memories, of, 200, request)
  assert string.contains(shown.1, "\"kind\":\"agent\",\"turn_id\":\"turn-")
  assert string.contains(shown.1, "\"id\":\"" <> memories.mine <> "\"")
  assert !string.contains(shown.1, "Theirs.")
  openapi_calls.covered(of, [shown, ..failures(of, memories, request)])
}

fn add(of: Operation, memories: Memories) -> Nil {
  let key = support.fresh("k")
  let request = fn(key, text) {
    call(Post, "memories")
    |> simulate.header("idempotency-key", key)
    |> with("text", text)
  }
  let first = ask(memories, of, 200, request(key, "Remember this."))
  let again = ask(memories, of, 200, request(key, "Remember this."))
  assert string.contains(first.1, "\"replayed\":false")
  assert again.1 == string.replace(first.1, "false", "true")
  openapi_calls.covered(
    of,
    list.flatten([
      [first, again],
      [
        ask(memories, of, 409, request(key, "Something else.")),
        ask(memories, of, 422, request("a.b", "x")),
        ask(memories, of, 422, request(support.fresh("k"), " ")),
      ],
      bad_bodies(of, memories, request(key, "x"), "text"),
      changing(of, memories, request(key, "x")),
    ]),
  )
}

fn correct(of: Operation, memories: Memories) -> Nil {
  let request = fn(id) {
    call(Put, "memories/" <> id) |> with("text", "Corrected.")
  }
  let mine = request(memories.mine)
  let stored = ask(memories, of, 200, mine)
  // A record of a team is not one of one's own.
  let hidden = ask(memories, of, 404, request(memories.theirs))
  assert hidden == ask(memories, of, 404, request(support.fresh("m")))
  openapi_calls.covered(
    of,
    list.flatten([
      [stored, hidden],
      [ask(memories, of, 422, with(mine, "text", ""))],
      bad_bodies(of, memories, mine, "text"),
      changing(of, memories, mine),
    ]),
  )
}

fn delete(of: Operation, memories: Memories) -> Nil {
  let request = call(Delete, "memories/" <> memories.mine)
  let failed = changing(of, memories, request)
  let done = ask(memories, of, 200, request)
  let gone = ask(memories, of, 404, request)
  openapi_calls.covered(of, [done, gone, ..failed])
}

fn share(of: Operation, memories: Memories) -> Nil {
  let path = "memories/" <> memories.mine <> "/share"
  let request = call(Post, path) |> with("team", memories.team)
  let first = ask(memories, of, 200, request)
  let again = ask(memories, of, 200, request)
  assert again.1 == string.replace(first.1, "false", "true")
  openapi_calls.covered(
    of,
    list.flatten([
      [first, again],
      [ask(memories, of, 404, with(request, "team", support.fresh("t")))],
      bad_bodies(of, memories, request, "team"),
      changing(of, memories, request),
    ]),
  )
}

fn of_team(of: Operation, memories: Memories) -> Nil {
  let request = call(Get, "teams/" <> memories.team <> "/memories")
  let shown = ask(memories, of, 200, request)
  assert string.contains(shown.1, "\"kind\":\"shared\"")
  assert !string.contains(shown.1, "Mine.")
  // Somebody else shared it, and the local user is a plain member.
  assert string.contains(shown.1, "\"author_name\":\"Colleague\"")
  assert string.contains(shown.1, "\"may_change\":false")
  let unknown = call(Get, "teams/" <> support.fresh("t") <> "/memories")
  openapi_calls.covered(of, [
    shown,
    ask(memories, of, 404, unknown),
    ..failures(of, memories, request)
  ])
}

/// The engine names a record that nobody has, then the one of the team and the
/// own one, for every question.
fn search(of: Operation, memories: Memories) -> Nil {
  let off = memories
  let database = memories.context.database
  let with_engine = fn(engine) {
    Memories(
      ..memories,
      context: Context(..memories.context, memory_engine: Some(engine)),
    )
  }
  let engine =
    hindsight_stub.finding(
      ["m-gone", memories.theirs, memories.mine],
      process.new_subject(),
    )
  let assert Ok(Some(_)) = memory.rebuild_index(database, engine)
  let memories = with_engine(engine)
  let request = call(Post, "memories/search") |> with("query", "Whose?")
  let in_team = fn(team) {
    simulate.json_body(
      request,
      json.object([
        #("query", json.string("Whose?")),
        #("team", json.string(team)),
      ]),
    )
  }
  let everywhere = ask(memories, of, 200, request)
  let assert [_, first, second] = string.split(everywhere.1, "\"id\":\"")
  assert string.starts_with(first, memories.theirs)
  assert string.contains(first, "\"team\":\"" <> memories.team <> "\"")
  assert string.starts_with(second, memories.mine)
  assert string.contains(second, "\"team\":null")
  let of_team = ask(memories, of, 200, in_team(memories.team))
  assert !string.contains(of_team.1, memories.mine)

  let unknown = ask(memories, of, 404, in_team(support.fresh("t")))
  assert unknown.1 == "{\"error\":\"unknown_team\"}"
  let volga = support.fresh("volga")
  let named = support.fresh("m")
  let assert Ok(_) =
    memory.add(
      memory.postgres(database),
      person: people.local_user.id,
      record_id: named,
      text: "The server is " <> volga,
    )
  let by_words =
    ask(off, of, 200, with(request, "query", "Is " <> volga <> " up?"))
  assert string.contains(by_words.1, named)
  let nothing = ask(off, of, 200, with(request, "query", "Zanzibar?"))
  assert nothing.1 == "{\"memories\":[]}"
  let silent = ask(with_engine(hindsight_stub.refusing(500)), of, 503, request)
  assert silent.1 == "{\"error\":\"try_again\"}"
  let refused = ask(with_engine(hindsight_stub.refusing(401)), of, 500, request)
  let failed = failures(of, memories, request)
  let without_key =
    api_session_support.without_form_key(memories.context, request)
  let team_is_a_number =
    simulate.json_body(
      request,
      json.object([#("query", json.string("x")), #("team", json.int(1))]),
    )
  let wrong = [
    ask(memories, of, 403, without_key),
    ask(memories, of, 422, with(request, "query", " ")),
    ask(memories, of, 422, with(request, "query", string.repeat("a", 1001))),
    ask(memories, of, 422, team_is_a_number),
    ..bad_bodies(of, memories, request, "query")
  ]
  let assert Ok(Nil) = memory.forget_index(database)
  let not_ready = ask(memories, of, 503, request)
  assert not_ready.1 == "{\"error\":\"memory_index_not_ready\"}"
  openapi_calls.covered(
    of,
    list.flatten([
      [everywhere, of_team, unknown, by_words, silent, refused, not_ready],
      wrong,
      failed,
    ]),
  )
}

/// A copy of the own record of the local user in the team.
fn own_copy(memories: Memories) -> String {
  let assert Ok(copy) =
    memory.share(
      memory.postgres(memories.context.database),
      person: people.local_user.id,
      record_id: memories.mine,
      team: memories.team,
      copy_id: support.fresh("m"),
    )
  copy.record_id
}

fn team_record(method: Method, memories: Memories, id: String) -> Request {
  call(method, "teams/" <> memories.team <> "/memories/" <> id)
}

fn correct_of_team(of: Operation, memories: Memories) -> Nil {
  let request = fn(id) {
    team_record(Put, memories, id) |> with("text", "Corrected.")
  }
  let mine = request(own_copy(memories))
  openapi_calls.covered(
    of,
    list.flatten([
      [
        ask(memories, of, 200, mine),
        ask(memories, of, 403, request(memories.theirs)),
        ask(memories, of, 404, request(memories.mine)),
        ask(memories, of, 422, with(mine, "text", "")),
      ],
      bad_bodies(of, memories, mine, "text"),
      changing(of, memories, mine),
    ]),
  )
}

fn delete_of_team(of: Operation, memories: Memories) -> Nil {
  let request = team_record(Delete, memories, own_copy(memories))
  let failed = changing(of, memories, request)
  let done = ask(memories, of, 200, request)
  openapi_calls.covered(of, [
    done,
    ask(memories, of, 404, request),
    ask(memories, of, 403, team_record(Delete, memories, memories.theirs)),
    ..failed
  ])
}
