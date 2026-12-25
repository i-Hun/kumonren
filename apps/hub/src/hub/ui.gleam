//// The pages of a signed-in person. Forms go only to the same origin.

import gleam/bit_array
import gleam/crypto
import gleam/http.{Get}
import gleam/http/response
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/access
import hub/approval_api
import hub/background_page
import hub/connect_accounts
import hub/context.{type Context}
import hub/mattermost/page as account_page
import hub/model_profile
import hub/pages
import hub/question_api
import hub/reply
import hub/session_api
import hub/sign_in
import hub/steps
import hub/steps_view
import hub/style
import hub/teams_ui
import people.{type Person, type Visit}
import wisp.{type Request, type Response}

/// Every page gets headers that let the browser load and send nothing outside
/// of the hub.
pub fn handle(request: Request, ctx: Context) -> Response {
  route(request, ctx)
  |> response.set_header(
    "content-security-policy",
    "default-src 'none'; style-src 'self'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'",
  )
  |> response.set_header("cache-control", "no-store")
  |> response.set_header("referrer-policy", "no-referrer")
  |> response.set_header("x-content-type-options", "nosniff")
}

fn nonce() -> String {
  crypto.strong_random_bytes(32) |> bit_array.base16_encode
}

fn offer(setting: Option(a)) -> pages.Offer {
  case setting {
    Some(_) -> pages.Offered
    None -> pages.NotOffered
  }
}

fn route(request: Request, ctx: Context) -> Response {
  case wisp.path_segments(request) {
    // First: a clause below takes more than the hub serves, such as all of
    // `/teams/`, where the settings may put this path.
    path if path == ctx.callback_path -> sign_in.handle(request, ctx)
    [] -> {
      use <- wisp.require_method(request, Get)
      use visit <- sign_in.greet(request, ctx)
      pages.question(
        visit,
        nonce(),
        nonce(),
        configured(ctx),
        mattermost: offer(ctx.mattermost),
        company: offer(ctx.company),
      )
    }
    ["ask"] -> {
      use visit <- sign_in.require_visit(request, ctx)
      use fields <- sign_in.form(request, ctx, visit.form_key)
      ask(ctx, visit.person, fields)
    }
    ["mattermost"] ->
      case ctx.mattermost {
        Some(mattermost) -> {
          use visit <- sign_in.require_visit(request, ctx)
          account_page.handle(request, ctx, mattermost.store, visit)
        }
        None -> wisp.not_found()
      }
    ["background"] ->
      case ctx.company {
        Some(_) -> {
          use visit <- sign_in.require_visit(request, ctx)
          background_page.handle(request, ctx, visit)
        }
        None -> wisp.not_found()
      }
    ["session", name] -> {
      use visit <- sign_in.require_visit(request, ctx)
      use <- wisp.require_method(request, Get)
      use id <- access.require_conversation(ctx, visit.person, name)
      conversation(ctx, visit, id, name)
    }
    ["style.css"] -> {
      use <- wisp.require_method(request, Get)
      style.sheet()
    }
    ["session", name, "turns", turn_id, "stop"] -> {
      use visit <- sign_in.require_visit(request, ctx)
      use _ <- sign_in.form(request, ctx, visit.form_key)
      use session_id <- access.require_conversation(ctx, visit.person, name)
      let stopped = session_api.stop_turn(ctx, session_id, turn_id)
      case stopped.status {
        // A turn that ended meanwhile is shown, not reported as a failure.
        200 | 409 -> wisp.redirect("/session/" <> name)
        _ -> stopped
      }
    }
    ["session", name, "turns", turn_id, "approvals", id] -> {
      use visit <- sign_in.require_visit(request, ctx)
      use fields <- sign_in.form(request, ctx, visit.form_key)
      use session_id <- access.require_conversation(ctx, visit.person, name)
      let to = approval_api.Answer(visit.person.id, session_id, turn_id, id)
      case
        list.key_find(fields, "decision"),
        list.key_find(fields, "action_digest")
      {
        Ok(decision), Ok(digest) -> {
          use _, _ <- approval_api.decide(ctx, to, decision, digest)
          wisp.redirect("/session/" <> name)
        }
        _, _ -> wisp.bad_request("Missing decision or action")
      }
    }
    ["session", name, "turns", turn_id, "questions", id] -> {
      use visit <- sign_in.require_visit(request, ctx)
      use fields <- sign_in.form(request, ctx, visit.form_key)
      use session_id <- access.require_conversation(ctx, visit.person, name)
      let to = question_api.Target(visit.person.id, session_id, turn_id, id)
      case list.key_find(fields, "answer") {
        Ok(answer) -> {
          let refused = case question_api.settle(ctx, to, answer) {
            Ok(_) -> None
            Error(failure) -> Some(question_api.refused(failure))
          }
          case refused {
            // Too late: the page shows what happened instead.
            Some(refused) if refused.status != 409 -> refused
            _ -> wisp.redirect("/session/" <> name)
          }
        }
        Error(Nil) -> wisp.bad_request("Missing answer")
      }
    }
    ["login", "accounts"] -> connect_accounts.step(request, ctx)
    ["teams", ..path] -> teams_ui.handle(request, ctx, path)
    _ -> sign_in.handle(request, ctx)
  }
}

fn configured(ctx: Context) -> String {
  "Configured model: "
  <> ctx.model
  <> " (profile "
  <> model_profile.name(ctx.model_profile)
  <> ")"
}

fn conversation(
  ctx: Context,
  visit: Visit,
  id: String,
  name: String,
) -> Response {
  use entries <- session_api.with_session(ctx, id)
  let turns =
    list.filter_map(entries, fn(priced) {
      option.to_result(priced.entry.turn, Nil)
    })
  case steps.read(ctx, turns) {
    Ok(traces) -> {
      let shown = steps_view.Shown(configured(ctx), traces)
      pages.session(visit, name, nonce(), shown, entries)
    }
    Error(response) -> response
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
    Ok(name), Ok(text), Ok(key) ->
      case bit_array.base16_decode(key) {
        Ok(<<_:bytes-size(32)>>) -> {
          use id <- access.open_conversation(ctx, person, name)
          case ctx.accept_message(id, key, text, person.id) {
            Ok(_) -> wisp.redirect("/session/" <> name)
            Error(reason) -> reply.refuse(reason)
          }
        }
        _ -> wisp.bad_request("Invalid message key")
      }
    _, _, _ -> wisp.bad_request("Missing question, session or message key")
  }
}
