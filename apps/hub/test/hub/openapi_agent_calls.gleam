//// The calls of the operations on agents that people wrote: success and each
//// error.

import gleam/http.{Get, Post}
import gleam/http/request
import gleam/json
import gleam/option.{None}
import gleam/string
import hub/agent_support
import hub/company_people
import hub/context.{Context}
import hub/key_support
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/skill_support.{type Skills}
import hub/support
import people
import wisp.{type Request}
import wisp/simulate

const path = "/api/v1/agent-quarantine"

pub fn quarantine(of: Operation) -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.hub(database, None)
  let name = support.fresh("agent")
  agent_support.publish(database, "company", name, 1, "", "Help.")
  let release = of.path == path <> "/release"
  let revision = case release {
    True -> 1
    False -> 0
  }
  let ask = fn(status, request) {
    openapi_calls.expect(context, of, status, request)
  }
  let asked = fn(name) {
    case of.method {
      Get ->
        openapi_calls.get(path)
        |> request.set_query([#("scope", "company"), #("name", name)])
      Post -> change(of.path, name, "  incident  ", revision)
      _ -> panic as "unexpected quarantine method"
    }
  }
  let good = asked(name)
  let denied = ask(403, good)
  // A program is never an operator, even when its owner is one. Exercise
  // both failures of the owner check without a second database.
  let key = key_support.key(context, admin)
  let program =
    request.set_header(good, "authorization", "Bearer " <> key.secret)
  let failed = fn(status, refusal) {
    let broken = Context(..context, is_active: fn(_) { Error(refusal) })
    openapi_calls.expect(broken, of, status, program)
  }
  let away = failed(503, people.TryAgain("away"))
  let defect = failed(500, people.Failed("defect"))
  let refused = ask(401, program)
  key_support.revoke(context, key)
  use <- company_people.local_administrator(database, admin)
  let shared = [
    denied,
    refused,
    away,
    defect,
    ask(401, openapi_calls.without_token(good)),
    ask(404, asked(support.fresh("unknown"))),
    ask(422, asked("")),
  ]
  case of.method {
    Get -> {
      let initial = ask(200, good)
      assert string.contains(initial.1, "\"revision\":0")
      openapi_calls.covered(of, [initial, ..shared])
    }
    Post -> {
      case release {
        True -> {
          let assert #(200, _) =
            support.send(context, change(path, name, "stop", 0))
          Nil
        }
        False -> Nil
      }
      let invalid = fn(reason) {
        ask(422, change(of.path, name, reason, revision))
      }
      let answers = [
        ask(400, openapi_calls.raw(good, "{")),
        ask(413, openapi_calls.raw(good, string.repeat(" ", 200_001))),
        ask(415, simulate.string_body(good, "Hello")),
        ask(422, change(of.path, name, "issue", -1)),
        invalid("   "),
        invalid("a\u{0000}b"),
        invalid(string.repeat("a", 501)),
        ask(409, change(of.path, name, "issue", revision + 1)),
        ..shared
      ]
      let changed = ask(200, good)
      assert string.contains(changed.1, "\"reason\":\"incident\"")
      openapi_calls.covered(of, [changed, ..answers])
    }
    _ -> panic as "unexpected quarantine method"
  }
}

fn change(
  path: String,
  name: String,
  reason: String,
  revision: Int,
) -> Request {
  openapi_calls.post(path, "change", [
    #("scope", json.string("company")),
    #("name", json.string(name)),
    #("reason", json.string(reason)),
    #("revision", json.int(revision)),
  ])
}

pub fn agent_operation(of: Operation) -> Nil {
  use skills <- skill_support.with_skills
  case of.method, of.path {
    Get, "/api/v1/written-agents" -> offered(of, skills)
    Get, "/api/v1/agent-parts" | Get, "/api/v1/agent-templates" ->
      of_a_scope(of, skills)
    _, path -> panic as { "no calls test for " <> path }
  }
}

fn offered(of: Operation, skills: Skills) -> Nil {
  let asked = openapi_calls.get(of.path)
  let assert "team/" <> foreign = skills.foreign
  let hidden =
    openapi_calls.expect(
      skills.context,
      of,
      404,
      request.set_query(asked, [#("team", foreign)]),
    )
  openapi_calls.covered(of, [hidden, ..common(of, skills, asked)])
}

/// What only whoever writes in the scope of the query reads.
fn of_a_scope(of: Operation, skills: Skills) -> Nil {
  let asked = fn(scope) {
    openapi_calls.get(of.path) |> request.set_query([#("scope", scope)])
  }
  let ask = fn(status, request) {
    openapi_calls.expect(skills.context, of, status, request)
  }
  openapi_calls.covered(of, [
    ask(403, asked("company")),
    ask(404, asked(skills.foreign)),
    ask(422, openapi_calls.get(of.path)),
    ..common(of, skills, asked(skill_support.mine))
  ])
}

/// Success, no token and the two ways in which the database fails.
fn common(
  of: Operation,
  skills: Skills,
  asked: Request,
) -> List(#(Int, String)) {
  let away = {
    use context <- broken.database_away(skills.context)
    openapi_calls.expect(context, of, 503, asked)
  }
  let defect = {
    use context <- broken.database_defect(skills.context)
    openapi_calls.expect(context, of, 500, asked)
  }
  [
    openapi_calls.expect(skills.context, of, 200, asked),
    openapi_calls.expect(
      skills.context,
      of,
      401,
      openapi_calls.without_token(asked),
    ),
    away,
    defect,
  ]
}
