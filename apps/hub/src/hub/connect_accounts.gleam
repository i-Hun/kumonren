//// One step after the sign-in of a company: the next server that wants a key of
//// this person. A provider that trusts the same company knows the person already
//// and sends the browser back without a question. No failure here keeps a person
//// out of Kumonren.

import gleam/json
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/api_caller
import hub/connect_run
import hub/connections_api
import hub/context.{type Context, McpTools}
import hub/reply
import mcp_hub
import people.{type Person}
import wisp.{type Request, type Response}

/// Only the signed-in browser with its form key can spend a step.
pub fn advance(request: Request, context: Context) -> Response {
  use caller <- api_caller.require_person(request, context)
  case caller {
    api_caller.Browser(visit:, ..) -> next(request, context, visit.person)
    api_caller.TokenHolder | api_caller.Program(..) ->
      reply.problem("no_browser_session", 409)
  }
}

fn next(request: Request, context: Context, person: Person) -> Response {
  case connect_run.read(request, context) {
    None -> home()
    Some(tried) ->
      case context.mcp {
        Some(McpTools(callback: Some(callback), catalog:, keys:, ..)) ->
          go_on(request, context, person, tried, #(catalog, keys, callback))
        Some(McpTools(callback: None, ..)) | None ->
          home() |> connect_run.clear(request, context)
      }
  }
}

fn go_on(
  request: Request,
  context: Context,
  person: Person,
  tried: List(String),
  mcp: #(mcp_hub.Catalog, mcp_hub.Keys, String),
) -> Response {
  let #(catalog, keys, callback) = mcp
  let next = {
    use scopes <- result.try(connections_api.scopes(context, person))
    let id = person.id
    use problem <- mcp_hub.next_person_sign_in(
      catalog,
      keys,
      scopes,
      id,
      tried,
      callback,
    )
    wisp.log_error("mcp catalog: " <> problem)
  }
  case next {
    Ok(Some(next)) ->
      reply.ok(
        [
          #("server", json.string(next.server)),
          #("address", json.string(next.address)),
        ],
        200,
      )
      |> connections_api.keep(request, context, next.attempt)
      |> connect_run.keep(request, next.tried)
    Ok(None) -> home() |> connect_run.clear(request, context)
    Error(failure) -> {
      wisp.log_error("accounts: " <> string.inspect(failure))
      home() |> connect_run.clear(request, context)
    }
  }
}

fn home() -> Response {
  reply.ok([#("address", json.string(connect_run.home))], 200)
}
