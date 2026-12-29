//// The calls of the operations on the curator of skills: success and each
//// error.

import gleam/http.{type Method, Get, Post, Put}
import gleam/http/request
import gleam/json
import gleam/list
import gleam/option.{None}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/skill_support.{type Skills}
import hub/support
import skill_curation
import skill_curator
import wisp.{type Request}
import wisp/simulate

pub fn curator_operation(of: Operation) -> Nil {
  use skills <- skill_support.with_skills
  let mine = skill_support.mine
  let name = skills.name
  case of.method, of.path {
    Get, "/api/v1/skill-curator/scopes" ->
      cover(of, skills, ask(Get, of.path, mine), 200, [])
    Get, "/api/v1/skill-curator/settings" ->
      scoped(of, skills, of.path, Get, 200)
    Get, "/api/v1/skill-curator/runs" -> scoped(of, skills, of.path, Get, 200)
    Get, "/api/v1/skill-curator/skills" -> scoped(of, skills, of.path, Get, 200)
    Get, "/api/v1/skill-curator/archive" ->
      scoped(of, skills, of.path, Get, 200)
    Post, "/api/v1/skill-curator/runs" ->
      changing(of, skills, of.path, Post, 202)
    Put, "/api/v1/skill-curator/settings" -> settings(of, skills)
    Put, "/api/v1/skill-curator/skills/{name}/excluded" -> {
      let path = "/api/v1/skill-curator/skills/" <> name <> "/excluded"
      let body = json.object([#("excluded", json.bool(True))])
      let request = fn(scope) {
        simulate.json_body(ask(Put, path, scope), body)
      }
      cover(of, skills, request(mine), 204, [
        #(403, request(skills.team)),
        #(404, request(skills.foreign)),
        #(422, simulate.json_body(ask(Put, path, mine), json.object([]))),
      ])
    }
    Post, "/api/v1/skill-curator/archive/{name}/restore" -> {
      let path = "/api/v1/skill-curator/archive/" <> name <> "/restore"
      let assert Ok(True) =
        skill_curator.archive(
          skills.context.database,
          mine,
          name,
          archived: True,
          run: None,
          by: "local",
        )
      cover(of, skills, ask(Post, path, mine), 204, [
        #(403, ask(Post, path, skills.team)),
        #(404, ask(Post, path, skills.foreign)),
        #(422, request.set_query(ask(Post, path, mine), [])),
      ])
    }
    Get, "/api/v1/skill-curator/runs/{id}" -> {
      let id = run(skills, mine, "done")
      let path = "/api/v1/skill-curator/runs/"
      cover(of, skills, ask(Get, path <> id, mine), 200, [
        #(404, ask(Get, path <> "none", mine)),
      ])
    }
    Post, "/api/v1/skill-curator/runs/{id}/undo" -> {
      let done = run(skills, mine, "done")
      let open = run(skills, mine, "running")
      let team = run(skills, skills.team, "done")
      let undo = fn(id) {
        ask(Post, "/api/v1/skill-curator/runs/" <> id <> "/undo", mine)
      }
      cover(of, skills, undo(done), 204, [
        #(403, undo(team)),
        #(404, undo("none")),
        #(409, undo(open)),
      ])
    }
    _, path -> panic as { "no calls test for " <> path }
  }
}

fn ask(method: Method, path: String, scope: String) -> Request {
  simulate.request(method, path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
  |> request.set_query([#("scope", scope)])
}

/// A run without changes in this state, and its id.
fn run(skills: Skills, scope: String, state: String) -> String {
  let id = support.fresh("run")
  let database = skills.context.database
  let assert Ok(True) =
    skill_curator.start_run(database, id, scope, "archive", [], [], "")
  case state {
    "running" -> Nil
    _ -> {
      let assert Ok(True) =
        skill_curator.finish_run(
          database,
          id,
          from: "running",
          to: state,
          report: skill_curation.empty_report,
          changes: [],
        )
      Nil
    }
  }
  id
}

/// The success, the refusals, no token and a database that is away.
fn cover(
  of: Operation,
  skills: Skills,
  request: Request,
  success: Int,
  refused: List(#(Int, Request)),
) -> Nil {
  let away = {
    use context <- broken.database_away(skills.context)
    openapi_calls.expect(context, of, 503, request)
  }
  let answers =
    list.map(refused, fn(one) {
      openapi_calls.expect(skills.context, of, one.0, one.1)
    })
  openapi_calls.covered(of, [
    openapi_calls.expect(skills.context, of, success, request),
    openapi_calls.expect(
      skills.context,
      of,
      401,
      openapi_calls.without_token(request),
    ),
    away,
    ..answers
  ])
}

/// A read: members of a team may, the company is closed to them.
fn scoped(
  of: Operation,
  skills: Skills,
  path: String,
  method: Method,
  success: Int,
) -> Nil {
  let mine = ask(method, path, skill_support.mine)
  cover(of, skills, mine, success, [
    #(403, ask(method, path, "company")),
    #(404, ask(method, path, skills.foreign)),
    #(422, request.set_query(mine, [])),
  ])
}

/// A change: only who publishes there.
fn changing(
  of: Operation,
  skills: Skills,
  path: String,
  method: Method,
  success: Int,
) -> Nil {
  let mine = ask(method, path, skill_support.mine)
  cover(of, skills, mine, success, [
    #(403, ask(method, path, skills.team)),
    #(404, ask(method, path, skills.foreign)),
    #(422, request.set_query(mine, [])),
  ])
}

fn settings(of: Operation, skills: Skills) -> Nil {
  let body = fn(limit) {
    let unset =
      list.map(
        [
          "curation", "merging", "rebuild", "target_bytes", "every_hours",
          "stale_days", "archive_days", "model",
        ],
        fn(field) { #(field, json.null()) },
      )
    json.object([#("limit_bytes", json.int(limit)), ..unset])
  }
  let request = fn(scope, limit) {
    simulate.json_body(ask(Put, of.path, scope), body(limit))
  }
  cover(of, skills, request(skill_support.mine, 5000), 200, [
    #(403, request(skills.team, 5000)),
    #(404, request(skills.foreign, 5000)),
    #(422, request(skill_support.mine, 1)),
  ])
}
