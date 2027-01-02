import gleam/http.{Get, Put}
import gleam/json
import gleam/option.{None}
import gleam/string
import hub/api_session_support
import hub/company_people
import hub/context.{type Context}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls as calls
import hub/support
import people
import wisp.{type Request}
import wisp/simulate

pub fn run(of: Operation) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  use admin <- company_people.with_administrator(database)
  let person = people.local_user.id
  let team = company_people.team_of(database, admin, person)
  company_people.lead(database, admin, team, person)
  let profile = "/api/v1/teams/" <> team <> "/profile"
  case of.method, of.path {
    Get, "/api/v1/team-profiles" -> {
      let request = calls.get(of.path)
      calls.covered(of, [
        calls.expect(context, of, 200, request),
        ..common(context, of, request)
      ])
    }
    Get, _ -> {
      let at = fn(team) { calls.get(string.replace(of.path, "{team}", team)) }
      let request = at(team)
      let unknown = at("missing")
      calls.covered(of, [
        calls.expect(context, of, 200, request),
        calls.expect(context, of, 404, unknown),
        ..common(context, of, request)
      ])
    }
    Put, _ -> put(context, of, profile)
    _, _ -> panic as "not a team profile operation"
  }
}

fn common(
  context: Context,
  of: Operation,
  request: Request,
) -> List(#(Int, String)) {
  let unauthorized =
    calls.expect(context, of, 401, calls.without_token(request))
  use away <- broken.database_away(context)
  let unavailable = calls.expect(away, of, 503, request)
  use defect <- broken.database_defect(context)
  [unauthorized, unavailable, calls.expect(defect, of, 500, request)]
}

fn write_request(path: String) -> Request {
  simulate.request(Put, path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
}

fn put(context: Context, of: Operation, profile: String) -> Nil {
  let body =
    json.object([
      #("name", json.string("Research")),
      #("mark", json.string("compass")),
    ])
  let write = write_request(profile)
  let request = simulate.json_body(write, body)
  let wrong_team =
    write_request("/api/v1/teams/missing/profile") |> simulate.json_body(body)
  calls.covered(of, [
    calls.expect(context, of, 200, request),
    calls.expect(context, of, 400, calls.raw(write, "{")),
    calls.expect(
      context,
      of,
      403,
      api_session_support.without_form_key(context, request),
    ),
    calls.expect(context, of, 404, wrong_team),
    calls.expect(
      context,
      of,
      413,
      calls.raw(write, string.repeat(" ", 200_001)),
    ),
    calls.expect(context, of, 415, simulate.string_body(write, "not JSON")),
    calls.expect(context, of, 422, calls.raw(write, "{}")),
    ..common(context, of, request)
  ])
}
