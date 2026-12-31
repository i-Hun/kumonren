//// No authored-page route can read a source item. This is the only projection:
//// membership before any call, live per-item grants, then a fresh snapshot.

import ffi
import gleam/bool
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/read_scope
import hub/reply
import hub/wiki_api
import hub/wiki_mcp
import hub/wiki_reach
import mcp_hub
import people.{type Person}
import rights
import storage
import wiki_checks
import wiki_sources as sources
import wisp.{type Request, type Response}

fn invalid() -> Response {
  reply.problem("invalid_source", 422)
}

fn ready(
  context: Context,
  person: Person,
  team: String,
  next: fn(String) -> Response,
) -> Response {
  use <- bool.guard(team == "" || string.contains(team, "\u{0000}"), invalid())
  use scope <- wiki_api.own_team(context, person, team)
  use on <- wiki_api.reached(wiki_reach.on(context, [scope]))
  case on {
    [] -> reply.problem("wiki_off", 404)
    _ -> next(scope)
  }
}

fn stored(
  value: Result(a, storage.Failure),
  next: fn(a) -> Response,
) -> Response {
  case value {
    Ok(found) -> next(found)
    Error(storage.Unavailable) -> reply.problem("try_again", 503)
    Error(storage.Constraint(_)) | Error(storage.Defect(_)) ->
      reply.defect("wiki source storage failed")
  }
}

const page_size = 10

const scan_ms = 5000

// Keep only windows with grants, with their private starting positions so the
// same rows can be checked again in the final snapshot.
type Grants =
  List(#(Int, List(sources.Page)))

pub fn read(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let query = wisp.get_query(request)
  let after = case list.key_find(query, "after") {
    Error(_) -> Ok(0)
    Ok(value) -> int.parse(value)
  }
  case list.key_find(query, "team"), after {
    Ok(team), Ok(after) if after >= 0 && after <= 9_007_199_254_740_991 -> {
      use scope <- ready(context, person, team)
      let deadline = ffi.monotonic_ms() + scan_ms
      use granted <- stored(
        scan(context, person.id, scope, after, deadline, page_size + 1, []),
      )
      use fresh <- wiki_api.snapshot(context)
      use scope <- ready(fresh, person, team)
      present(fresh, person, scope, granted)
    }
    _, _ -> invalid()
  }
}

// Check one bounded SQL window at a time, in parallel. A run of denials must
// neither end the search nor turn into a cursor for the reader.
fn scan(
  context: Context,
  reader: String,
  scope: String,
  after: Int,
  deadline: Int,
  needed: Int,
  grants: Grants,
) -> Result(Grants, storage.Failure) {
  use <- bool.guard(needed <= 0 || ffi.monotonic_ms() >= deadline, Ok(grants))
  use rows <- result.try(sources.pages(context.database, scope, after))
  use <- bool.guard(ffi.monotonic_ms() >= deadline, Ok(grants))
  let pending =
    list.map(rows, fn(row) {
      let answer = process.new_subject()
      let _ =
        process.spawn_unlinked(fn() {
          process.send(answer, wiki_mcp.allowed(context, reader, row))
        })
      #(row, answer)
    })
  let allowed =
    list.filter_map(pending, fn(pair) {
      let left = int.max(0, deadline - ffi.monotonic_ms())
      case process.receive(pair.1, left) {
        Ok(True) -> Ok(pair.0)
        Ok(False) | Error(Nil) -> Error(Nil)
      }
    })
  let grants = case allowed {
    [] -> grants
    _ -> [#(after, allowed), ..grants]
  }
  case list.drop(rows, page_size) {
    [last] -> {
      let remaining = needed - list.length(allowed)
      scan(context, reader, scope, last.id, deadline, remaining, grants)
    }
    _ -> Ok(grants)
  }
}

fn present(
  context: Context,
  person: Person,
  scope: String,
  granted: Grants,
) -> Response {
  let db = context.database
  let store = rights.in_transaction(db)
  use managed <- wiki_api.reached(
    case rights.scopes(store, person.id, rights.Publish) {
      Ok(scopes) -> Ok(list.contains(scopes, scope))
      Error(refusal) -> Error(wiki_reach.RightsUnread(refusal))
    },
  )
  use status <- stored(sources.status(db, scope))
  // A concurrent update, disconnect or tombstone invalidates the old grant,
  // including the grant that would establish there is another page.
  use windows <- stored(
    list.try_map(list.reverse(granted), fn(window) {
      use current <- result.map(sources.pages(db, scope, window.0))
      list.filter(window.1, list.contains(current, _))
    }),
  )
  let #(visible, more) = list.split(list.flatten(windows), page_size)
  let next = case more, list.last(visible) {
    [_, ..], Ok(last) -> last.id
    _, _ -> 0
  }
  case wiki_checks.inspect(db, scope) {
    Error(refusal) -> wiki_api.refused(refusal)
    Ok(findings) ->
      reply.ok(
        [
          #("may_manage", json.bool(managed)),
          #("sources", json.array(status, source_json)),
          #("pages", json.array(visible, page_json)),
          #("next", json.int(next)),
          #("checks", json.array(findings, finding_json)),
        ],
        200,
      )
      |> read_scope.of(scope)
  }
}

pub fn write(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use body <- wisp.require_json(request)
  let decoder = {
    use team <- decode.field("team", decode.string)
    use server <- decode.field("server", decode.string)
    use kind <- decode.field("kind", decode.string)
    use minutes <- decode.field("minutes", decode.int)
    decode.success(#(team, server, kind, minutes))
  }
  case decode.run(body, decoder) {
    Error(_) -> invalid()
    Ok(#(team, server, kind, minutes)) -> {
      use scope <- ready(context, person, team)
      let db = context.database
      case rights.check(rights.postgres(db), person.id, rights.Publish, scope) {
        Error(refusal) -> wiki_api.denied(refusal)
        Ok(Nil) -> {
          use <- bool.guard(
            !mcp_hub.valid_server_name(server)
              || !sources.valid_schedule(kind, minutes),
            invalid(),
          )
          let place = case minutes {
            0 -> Ok("")
            _ -> wiki_mcp.available(context, scope, server, person.id)
          }
          case place {
            Error(_) -> invalid()
            Ok(place) -> {
              let source =
                sources.Source(scope, server, kind, person.id, place, minutes)
              let authorize = wiki_reach.authorize(
                person.id,
                rights.Publish,
                _,
                scope,
              )
              use saved <- stored(sources.configure(db, source, authorize))
              case saved {
                True -> wisp.response(204)
                False -> invalid()
              }
            }
          }
        }
      }
    }
  }
}

fn source_json(source: sources.Status) -> json.Json {
  json.object([
    #("server", json.string(source.server)),
    #("kind", json.string(source.kind)),
    #("minutes", json.int(source.minutes)),
    #("last_success", json.string(source.last_success)),
    #("error", json.string(source.error)),
  ])
}

fn page_json(page: sources.Page) -> json.Json {
  json.object([
    #("server", json.string(page.server)),
    #("kind", json.string(page.kind)),
    #("title", json.string(page.title)),
    #("body", json.string(page.body)),
    #("version", json.string(page.version)),
    #("url", json.string(page.url)),
  ])
}

fn finding_json(finding: wiki_checks.Finding) -> json.Json {
  json.object([
    #("id", json.string(finding.id)),
    #("title", json.string(finding.title)),
    #("issues", json.array(finding.issues, json.string)),
  ])
}
