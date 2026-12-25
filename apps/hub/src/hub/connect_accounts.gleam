//// One step after the sign-in of a company: the next server that wants a key of
//// this person. A provider that trusts the same company knows the person already
//// and sends the browser back without a question. No failure here keeps a person
//// out of Kumoren.

import gleam/http.{Get}
import gleam/http/response
import gleam/list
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

type Next {
  Next(server: String, attempt: String, address: String)
}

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
          |> connect_run.keep(
            request,
            Run(..run, tried: [next.server, ..run.tried]),
          )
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

/// Also a server with a key is asked again: the old key may have ended with the
/// last session at the provider.
fn next(
  ctx: Context,
  person: Person,
  run: Run,
) -> Result(Option(Next), storage.Failure) {
  case ctx.mcp {
    Some(McpTools(callback: Some(callback), catalog:, keys:, ..)) -> {
      use scopes <- result.try(connections_api.scopes(ctx, person))
      let report = fn(problem) { wisp.log_error("mcp catalog: " <> problem) }
      use found <- result.try(mcp_hub.person_keys.list(
        catalog,
        keys,
        scopes,
        person.id,
        report,
      ))
      let waiting =
        list.find(found, fn(one) {
          one.at_sign_in && !list.contains(run.tried, one.server)
        })
      case waiting {
        Error(Nil) -> Ok(None)
        Ok(one) -> {
          use begun <- result.map(mcp_hub.person_keys.begin(
            catalog,
            scopes,
            one.server,
            person.id,
            callback <> one.server,
          ))
          use #(attempt, address) <- option.map(begun)
          Next(server: one.server, attempt:, address:)
        }
      }
    }
    Some(McpTools(callback: None, ..)) | None -> Ok(None)
  }
}

/// A page and not a redirect: browsers follow only some twenty redirects in a row.
/// When a provider is down, the person can go on without it.
fn passing(next: Next, run: Run) -> Response {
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
