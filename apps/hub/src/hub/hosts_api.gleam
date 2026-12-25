//// The lists of hosts of sandboxes in the public API. `hub/host_lists` holds
//// what they do; these routes only read the request and write the answer.

import egress
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/context.{type Context}
import hub/host_lists.{type Scope}
import hub/reply
import people.{type Person}
import rights
import storage
import wisp.{type Request, type Response}

pub fn company(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  show(context, person, host_lists.Company)
}

pub fn team(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team] -> show(context, person, host_lists.Team(team))
    _ -> wisp.not_found()
  }
}

pub fn put_company(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  put(request, context, person, host_lists.Company)
}

pub fn put_team(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team] -> put(request, context, person, host_lists.Team(team))
    _ -> wisp.not_found()
  }
}

pub fn reset_company(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  save(context, person, host_lists.Company, None)
}

pub fn reset_team(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team] -> save(context, person, host_lists.Team(team), None)
    _ -> wisp.not_found()
  }
}

fn show(context: Context, person: Person, scope: Scope) -> Response {
  case host_lists.read(context, person, scope) {
    Ok(host_lists.Shown(hosts:, editing:)) -> {
      let may_change = case editing {
        host_lists.MayChange -> True
        host_lists.MayNotChange -> False
      }
      reply.ok(
        [
          #("hosts", json.nullable(hosts, json.array(_, json.string))),
          #("may_change", json.bool(may_change)),
        ],
        200,
      )
    }
    Error(failure) -> refuse(failure)
  }
}

fn put(
  request: Request,
  context: Context,
  person: Person,
  scope: Scope,
) -> Response {
  use body <- wisp.require_json(request)
  let decoder = decode.at(["hosts"], decode.list(decode.string))
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(hosts) ->
      case list.try_map(hosts, one_host) {
        Ok(hosts) -> save(context, person, scope, Some(list.unique(hosts)))
        Error(NotOneHost) ->
          reply.ok(
            [
              #("error", json.string("invalid")),
              #("field", json.string("hosts")),
            ],
            422,
          )
      }
  }
}

type NotOneHost {
  NotOneHost
}

/// Each entry is one name: a comma would make it two.
fn one_host(text: String) -> Result(String, NotOneHost) {
  case string.contains(text, ","), egress.names(text) {
    False, Ok([name]) -> Ok(name)
    _, _ -> Error(NotOneHost)
  }
}

fn save(
  context: Context,
  person: Person,
  scope: Scope,
  hosts: Option(List(String)),
) -> Response {
  case host_lists.change(context, person, scope, hosts) {
    Ok(Nil) -> wisp.response(204)
    Error(failure) -> refuse(failure)
  }
}

/// Whoever may not see or change a list gets the answer of a team that does not
/// exist, as for its roles.
fn refuse(failure: host_lists.Failure) -> Response {
  case failure {
    host_lists.NotAllowed
    | host_lists.Rights(rights.NotFound)
    | host_lists.Rights(rights.Denied)
    | host_lists.Rights(rights.Invalid(_)) -> reply.problem("unknown_team", 404)
    host_lists.Rights(rights.TryAgain)
    | host_lists.Database(storage.Unavailable) ->
      reply.problem("try_again", 503)
    host_lists.Rights(rights.TeamExists)
    | host_lists.Rights(rights.RoleChanged)
    | host_lists.Rights(rights.LastAdministrator)
    | host_lists.Rights(rights.AdministratorExists)
    | host_lists.Rights(rights.Failed(_))
    | host_lists.Database(storage.Constraint(_))
    | host_lists.Database(storage.Defect(_)) ->
      reply.defect("hosts: " <> string.inspect(failure))
  }
}
