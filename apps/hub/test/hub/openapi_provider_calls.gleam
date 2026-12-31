//// The calls of the operations on the providers of models: success and each
//// error.

import exception
import gleam/erlang/process
import gleam/http.{Delete, Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import hub/api_session_support
import hub/company_people
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls as calls
import hub/provider_support as fixture
import hub/support
import model_providers
import wisp/simulate

pub fn provider_operation(of: Operation) -> Nil {
  use database <- support.with_database
  let #(context, admin, id) =
    support.hub(database, None) |> api_session_support.company("Ada")
  let context = fixture.hub(context, string.repeat("s", 32), None)
  use <- company_people.appointed(database, id)
  let name = support.fresh("p")
  let path = string.replace(of.path, "{name}", name)
  let address = fixture.serve(process.new_subject())
  let ask = fn(status, request) { calls.expect(context, of, status, request) }
  let body = fixture.openai(address, [])
  let write = fn(body) { fixture.change(admin, of.method, path, body) }
  let #(company, other, _) = api_session_support.company(context, "Bo")
  let foreign = fn(request) { calls.expect(company, of, 403, request) }
  use <- exception.defer(fn() {
    let assert Ok(_) = model_providers.remove(database, name)
  })
  let #(request, answers) = case of.method, of.path {
    Get, "/api/v1/model-providers" -> {
      let assert #(200, _) =
        fixture.change(admin, Put, "/api/v1/model-providers/" <> name, body)
        |> support.send(context, _)
      let request = api_session_support.ask(admin, Get, path)
      #(request, [
        ask(200, request),
        foreign(api_session_support.ask(other, Get, path)),
      ])
    }
    Delete, _ -> {
      let assert #(200, _) =
        fixture.change(admin, Put, path, body) |> support.send(context, _)
      let request =
        api_session_support.ask(admin, Delete, path)
        |> api_session_support.with_key(admin.form_key)
      #(request, [
        ask(204, request),
        ask(404, request),
        ask(403, api_session_support.with_key(request, "wrong")),
        api_session_support.ask(other, Delete, path)
          |> api_session_support.with_key(other.form_key)
          |> foreign,
      ])
    }
    Put, _ | Post, _ -> {
      let request = write(body)
      #(request, [
        ask(200, request),
        ask(
          409,
          write(
            fixture.openai("", [
              #("kind", json.string("anthropic")),
              #("revision", json.int(1)),
            ]),
          ),
        ),
        ask(422, write(json.object([]))),
        ask(422, write(fixture.openai("", []))),
        ask(403, api_session_support.with_key(request, "wrong")),
        ask(400, calls.raw(request, "{")),
        ask(413, calls.raw(request, string.repeat(" ", 300_000))),
        ask(415, simulate.header(request, "content-type", "text/plain")),
        foreign(fixture.change(other, of.method, path, body)),
      ])
    }
    _, path -> panic as { "no calls test for " <> path }
  }
  let refused = ask(401, calls.without_token(request))
  use away <- broken.database_away(context)
  let unavailable = calls.expect(away, of, 503, request)
  use defect <- broken.database_defect(context)
  let broken = calls.expect(defect, of, 500, request)
  calls.covered(of, list.append([refused, unavailable, broken], answers))
}
