//// One step after the sign-in of a company: the next server that wants a key of
//// this person. A provider that trusts the same company knows the person already
//// and sends the browser back without a question. No failure here keeps a person
//// out of Kumoren.

import gleam/http.{Get, Post}
import gleam/http/response
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/api_caller
import hub/attempt_cookie
import hub/connect_run.{type Run, Run}
import hub/connections_api
import hub/context.{type Context, McpTools}
import hub/pages
import hub/reply
import hub/sign_in
import lustre/attribute as a
import lustre/element/html as h
import mcp_hub
import people.{type Person}
import wisp.{type Request, type Response}

pub fn step(request: Request, ctx: Context) -> Response {
  use <- wisp.require_method(request, Get)
  case ctx.web_ui {
    Some(_) -> wisp.redirect("/app/accounts")
    None -> {
      use visit <- sign_in.require_visit(request, ctx)
      next(request, ctx, visit.person)
    }
  }
}

/// Only the signed-in browser with its form key can spend a step.
pub fn advance(request: Request, ctx: Context) -> Response {
  use caller <- api_caller.require_person(request, ctx)
  case caller {
    api_caller.Browser(visit:, ..) -> next(request, ctx, visit.person)
    api_caller.TokenHolder | api_caller.Program(..) ->
      reply.problem("no_browser_session", 409)
  }
}

fn next(request: Request, ctx: Context, person: Person) -> Response {
  case connect_run.read(request, ctx) {
    Error(Nil) -> {
      let home = case request.method == Post {
        True -> attempt_cookie.NewInterface
        False -> attempt_cookie.OldPages
      }
      destination(request, None, attempt_cookie.first_page(home))
    }
    Ok(run) ->
      case ctx.mcp {
        Some(McpTools(callback: Some(callback), catalog:, keys:, ..)) ->
          go_on(request, ctx, person, run, #(catalog, keys, callback))
        Some(McpTools(callback: None, ..)) | None -> home(request, ctx, run)
      }
  }
}

fn go_on(
  request: Request,
  ctx: Context,
  person: Person,
  run: Run,
  mcp: #(mcp_hub.Catalog, mcp_hub.Keys, String),
) -> Response {
  let #(catalog, keys, callback) = mcp
  let next = {
    use scopes <- result.try(connections_api.scopes(ctx, person))
    let id = person.id
    let tried = run.tried
    use problem <- mcp_hub.person_keys.next(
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
      destination(request, Some(next.server), next.address)
      |> connections_api.keep(request, ctx, next.attempt)
      |> connect_run.keep(request, Run(..run, tried: next.tried))
    Ok(None) -> home(request, ctx, run)
    Error(failure) -> {
      wisp.log_error("accounts: " <> string.inspect(failure))
      home(request, ctx, run)
    }
  }
}

fn home(request: Request, ctx: Context, run: Run) -> Response {
  destination(request, None, attempt_cookie.first_page(run.home))
  |> connect_run.clear(request, ctx)
}

fn destination(
  request: Request,
  server: Option(String),
  address: String,
) -> Response {
  case request.method == Post, server {
    False, None -> wisp.redirect(address)
    False, Some(name) -> passing(name, address)
    True, None -> reply.ok([#("address", json.string(address))], 200)
    True, Some(name) ->
      reply.ok(
        [#("server", json.string(name)), #("address", json.string(address))],
        200,
      )
  }
}

/// A page and not a redirect: browsers follow only some twenty redirects in a row.
/// While a provider keeps the person waiting, they can go on without it.
fn passing(server: String, address: String) -> Response {
  pages.page(
    "Connecting your accounts",
    [
      h.p([], [h.a([a.href(address)], [h.text(server)])]),
      h.p([], [
        h.a([a.href(connect_run.path)], [h.text("Go on without it")]),
      ]),
    ],
    200,
  )
  |> response.set_header("refresh", "0; url=" <> address)
}
