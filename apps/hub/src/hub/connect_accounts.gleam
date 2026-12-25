//// One step after the sign-in of a company: the next server that wants a key of
//// this person. A provider that trusts the same company knows the person already
//// and sends the browser back without a question. No failure here keeps a person
//// out of Kumoren.

import gleam/http.{Get}
import gleam/http/response
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/attempt_cookie.{type Home}
import hub/connect_run.{type Run, Run}
import hub/connections_api
import hub/context.{type Context, McpTools}
import hub/pages
import hub/sign_in
import lustre/attribute as a
import lustre/element/html as h
import mcp_hub
import people.{type Person}
import wisp.{type Request, type Response}

pub fn step(request: Request, ctx: Context) -> Response {
  use <- wisp.require_method(request, Get)
  use visit <- sign_in.require_visit(request, ctx)
  case connect_run.read(request, ctx) {
    Error(Nil) -> wisp.redirect("/")
    Ok(run) ->
      case ctx.mcp {
        Some(McpTools(callback: Some(callback), catalog:, keys:, ..)) ->
          go_on(request, ctx, visit.person, run, #(catalog, keys, callback))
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
      passing(next.server, next.address, run.home)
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
  wisp.redirect(attempt_cookie.first_page(run.home))
  |> connect_run.clear(request, ctx)
}

/// A page and not a redirect: browsers follow only some twenty redirects in a row.
/// When a provider is down, the person can go on without it.
fn passing(server: String, address: String, home: Home) -> Response {
  pages.page(
    "Connecting your accounts",
    [
      h.p([], [h.a([a.href(address)], [h.text(server)])]),
      h.p([], [
        h.a([a.href(attempt_cookie.first_page(home))], [
          h.text("Go on without it"),
        ]),
      ]),
    ],
    200,
  )
  |> response.set_header("refresh", "0; url=" <> address)
}
