//// The pages of a signed-in person. Forms go only to the same origin.

import gleam/bit_array
import gleam/crypto
import gleam/http.{Get}
import gleam/http/response
import gleam/list
import hub/access
import hub/context.{type Context}
import hub/pages
import hub/reply
import hub/session_api
import hub/sign_in
import people.{type Person}
import wisp.{type Request, type Response}

pub fn handle(request: Request, ctx: Context) -> Response {
  route(request, ctx)
  |> response.set_header(
    "content-security-policy",
    "default-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'",
  )
  |> response.set_header("cache-control", "no-store")
  |> response.set_header("referrer-policy", "no-referrer")
  |> response.set_header("x-content-type-options", "nosniff")
}

fn nonce() -> String {
  crypto.strong_random_bytes(32) |> bit_array.base16_encode
}

fn route(request: Request, ctx: Context) -> Response {
  case wisp.path_segments(request) {
    [] -> {
      use <- wisp.require_method(request, Get)
      use visit <- sign_in.greet(request, ctx)
      let id = nonce()
      case access.allows(ctx, visit.person, access.Conversation(id)) {
        True -> pages.question(visit, id, nonce())
        False -> pages.nothing_yet(visit)
      }
    }
    ["ask"] -> {
      use visit <- sign_in.require_visit(request, ctx)
      use fields <- sign_in.form(request, visit.form_key)
      ask(ctx, visit.person, fields)
    }
    ["session", id] -> {
      use visit <- sign_in.require_visit(request, ctx)
      use <- wisp.require_method(request, Get)
      use <- access.require_conversation(ctx, visit.person, id)
      session_api.with_session(ctx, id, pages.session(visit, id, nonce(), _))
    }
    _ -> sign_in.handle(request, ctx)
  }
}

// A rendered form owns one key, independent of the session and the CSRF nonce.
// Only a validated session id reaches the redirect.
fn ask(
  ctx: Context,
  person: Person,
  fields: List(#(String, String)),
) -> Response {
  case
    list.key_find(fields, "id"),
    list.key_find(fields, "question"),
    list.key_find(fields, "key")
  {
    Ok(id), Ok(text), Ok(key) ->
      case bit_array.base16_decode(key) {
        Ok(<<_:bytes-size(32)>>) -> {
          use <- access.require_conversation(ctx, person, id)
          case ctx.accept_message(id, key, text) {
            Ok(_) -> wisp.redirect("/session/" <> id)
            Error(reason) -> reply.refuse(reason)
          }
        }
        _ -> wisp.bad_request("Invalid message key")
      }
    _, _, _ -> wisp.bad_request("Missing question, session or message key")
  }
}
