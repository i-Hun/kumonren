//// The calls of the operations on how a company signs in: success and each error.

import gleam/http.{Delete, Get, Post, Put}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support.{type Browser}
import hub/context.{Context}
import hub/first_administrator
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls as calls
import hub/sign_in_settings_support.{type World} as fixture
import hub/support
import people
import pog
import rights
import sign_in_providers
import wisp.{type Request}
import wisp/simulate

pub fn settings_operation(of: Operation) -> Nil {
  use world <- fixture.world
  let #(_, other, _) = api_session_support.company(world.context, "Bo")
  let ask = fn(status, request) {
    calls.expect(world.context, of, status, request)
  }
  let #(request, answers) = case of.method, of.path {
    Get, _ -> {
      add(world)
      let request = api_session_support.ask(world.admin, Get, of.path)
      #(request, [
        ask(200, request),
        ask(403, api_session_support.ask(other, Get, of.path)),
      ])
    }
    Put, "/api/v1/directory-settings" -> {
      let write = change(world.admin, of, of.path, _)
      let request = write(directory([]))
      let stored = ask(204, request)
      let changed = ask(409, request)
      let assert Ok(_) =
        pog.query("delete from directory.settings")
        |> pog.execute(world.database)
      #(request, [
        stored,
        changed,
        ask(422, write(directory(["staff"]))),
        ask(422, write(json.object([]))),
        ..broken_bodies(ask, request)
      ])
    }
    Put, _ -> {
      let path = string.replace(of.path, "{name}", world.name)
      let write = change(world.admin, of, path, _)
      let request = write(fixture.form(world, []))
      let stored = ask(200, request)
      let changed = ask(409, request)
      let path = string.replace(of.path, "{name}", "other")
      let refused =
        change(
          world.admin,
          of,
          path,
          fixture.form(world, [#("label", json.string(""))]),
        )
      let answers = [
        stored,
        changed,
        ask(422, refused),
        ask(422, write(json.object([]))),
        ..broken_bodies(ask, request)
      ]
      // The rest starts without the provider.
      let assert Ok(True) = sign_in_providers.remove(world.database, world.name)
      #(request, answers)
    }
    Post, _ -> {
      let request =
        api_session_support.ask(world.admin, Post, of.path)
        |> api_session_support.with_key(world.admin.form_key)
      #(request, [
        ask(201, request),
        ask(403, api_session_support.with_key(request, "wrong")),
      ])
    }
    Delete, "/api/v1/directory-keys/{id}" -> {
      let assert #(201, made) =
        fixture.send(world, world.admin, Post, "directory-keys", None)
      let id = support.text_of(made, "id")
      removed(world, ask, string.replace(of.path, "{id}", id))
    }
    Delete, _ -> {
      add(world)
      removed(world, ask, string.replace(of.path, "{name}", world.name))
    }
    _, path -> panic as { "no calls test for " <> path }
  }
  let refused = ask(401, calls.without_token(request))
  let alone = without_company(world, of, request)
  use away <- broken.database_away(world.context)
  let unavailable = calls.expect(away, of, 503, request)
  use defect <- broken.database_defect(world.context)
  let broken = calls.expect(defect, of, 500, request)
  calls.covered(of, list.append([refused, alone, unavailable, broken], answers))
}

type Ask =
  fn(Int, Request) -> #(Int, String)

fn add(world: World) -> Nil {
  let path = "sign-in-providers/" <> world.name
  let form = Some(fixture.form(world, []))
  let assert #(200, _) = fixture.send(world, world.admin, Put, path, form)
  Nil
}

fn change(by: Browser, of: Operation, path: String, body: Json) -> Request {
  api_session_support.ask(by, of.method, path)
  |> api_session_support.with_key(by.form_key)
  |> simulate.json_body(body)
}

fn directory(groups: List(String)) -> Json {
  json.object([
    #(
      "settings",
      json.object([
        #("claim", json.string("sub")),
        #("role_groups", json.array(groups, json.string)),
        #("allowed_groups", json.array([], json.string)),
      ]),
    ),
    #("revision", json.null()),
  ])
}

fn broken_bodies(ask: Ask, request: Request) -> List(#(Int, String)) {
  [
    ask(400, calls.raw(request, "{")),
    ask(403, api_session_support.with_key(request, "wrong")),
    ask(413, calls.raw(request, string.repeat(" ", 300_000))),
    ask(415, simulate.header(request, "content-type", "text/plain")),
  ]
}

fn removed(
  world: World,
  ask: Ask,
  path: String,
) -> #(Request, List(#(Int, String))) {
  let request =
    api_session_support.ask(world.admin, Delete, path)
    |> api_session_support.with_key(world.admin.form_key)
  #(request, [
    ask(204, request),
    ask(404, request),
    ask(403, api_session_support.with_key(request, "wrong")),
  ])
}

/// The local user is the only person of an installation without a company.
fn without_company(
  world: World,
  of: Operation,
  request: Request,
) -> #(Int, String) {
  let store = rights.postgres(world.database)
  let local = people.local_user.id
  let become = fn(old, new) {
    let assert Ok(Nil) =
      rights.remove_person(store, member: old, by: "installation")
    let assert Ok(Nil) = first_administrator.appoint(world.database, new)
    Nil
  }
  become(world.admin_id, local)
  let request =
    simulate.header(request, "authorization", "Bearer " <> support.access_token)
  let context = Context(..world.context, company: None)
  let answer = calls.expect(context, of, 409, request)
  become(local, world.admin_id)
  answer
}
