//// One step after the sign-in of a company: the next server that wants a key of
//// this person. A provider that trusts the same company knows the person already
//// and sends the browser back without a question. No failure here keeps a person
//// out of Kumoren.

import gleam/http.{Get}
import gleam/http/response
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/attempt_cookie
import hub/connect_run.{type Run, Run}
import hub/connections_api
import hub/context.{type Context, McpTools}
import hub/pages
import hub/sign_in
import lustre/attribute as a
import lustre/element/html as h
import mcp_hub
import people.{type Person}
import storage
import wisp.{type Request, type Response}

pub fn step(request: Request, ctx: Context) -> Response {
  use <- wisp.require_method(request, Get)
  use visit <- sign_in.require_visit(request, ctx)
  case connect_run.read(request, ctx) {
    Error(Nil) -> wisp.redirect("/")
    Ok(run) ->
      case next(ctx, visit.person, run) {
        Ok(Some(next)) ->
          passing(next, run)
          |> connections_api.keep(request, ctx, next.attempt)
          |> connect_run.keep(request, Run(..run, tried: next.tried))
        Ok(None) -> home(request, ctx, run)
        Error(failure) -> {
          wisp.log_error("accounts: " <> string.inspect(failure))
          home(request, ctx, run)
        }
      }
  }
}

fn home(request: Request, ctx: Context, run: Run) -> Response {
  wisp.redirect(attempt_cookie.first_page(run.home))
  |> connect_run.clear(request, ctx)
}

fn next(
  ctx: Context,
  person: Person,
  run: Run,
) -> Result(Option(mcp_hub.NextSignIn), storage.Failure) {
  case ctx.mcp {
    Some(McpTools(callback: Some(callback), catalog:, keys:, ..)) -> {
      use scopes <- result.try(connections_api.scopes(ctx, person))
      use problem <- mcp_hub.person_keys.next(
        catalog,
        keys,
        scopes,
        person.id,
        run.tried,
        callback,
      )
      wisp.log_error("mcp catalog: " <> problem)
    }
    Some(McpTools(callback: None, ..)) | None -> Ok(None)
  }
}

/// A page and not a redirect: browsers follow only some twenty redirects in a row.
/// When a provider is down, the person can go on without it.
fn passing(next: mcp_hub.NextSignIn, run: Run) -> Response {
  pages.page(
    "Connecting your accounts",
    [
      h.p([], [h.a([a.href(next.address)], [h.text(next.server)])]),
      h.p([], [
        h.a([a.href(attempt_cookie.first_page(run.home))], [
          h.text("Go on without it"),
        ]),
      ]),
    ],
    200,
  )
  |> response.set_header("refresh", "0; url=" <> next.address)
}
