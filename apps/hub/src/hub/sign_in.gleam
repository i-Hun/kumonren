//// Sign-in at the provider of a company and the way back from the provider.
//// The browser returns to the app. No address in a request chooses where a
//// fresh session goes.

import gleam/bool
import gleam/http.{Get}
import gleam/http/response
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/api_caller
import hub/attempt_cookie
import hub/connect_run
import hub/context.{type Context}
import hub/cookies
import hub/emergency
import hub/first_administrator
import hub/record
import hub/reply
import hub/setup/verification
import people.{type Visit}
import wisp.{type Request, type Response}

/// The sign-in link advertised by the browser session API.
pub const app_path = "/login/company?to=app"

/// The same for a program in a terminal.
pub const terminal_path = "/login/terminal"

const background_path = "/app/background"

/// Serves company sign-in, background grants and the provider callback.
pub fn handle(request: Request, context: Context) -> Response {
  route(request, context)
  |> response.set_header(
    "content-security-policy",
    "default-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'",
  )
  |> response.set_header("cache-control", "no-store")
  |> response.set_header("referrer-policy", "no-referrer")
  |> response.set_header("x-content-type-options", "nosniff")
}

fn route(request: Request, context: Context) -> Response {
  use <- wisp.require_method(request, Get)
  case wisp.path_segments(request), context.company {
    ["login", "company"], Some(provider) ->
      begin(request, provider, attempt_cookie.ForSession)
    ["login", "terminal"], Some(provider) ->
      case verification.challenge(request) {
        Ok(challenge) ->
          begin(request, provider, attempt_cookie.ForTerminal(challenge))
        Error(verification.InvalidProof) ->
          reply.problem("invalid_setup_challenge", 400)
      }
    ["login", "background"], Some(_) -> begin_grant(request, context)
    path, Some(provider) if path == context.callback_path ->
      finish(request, context, provider)
    _, _ -> wisp.not_found()
  }
}

fn visit(request: Request, context: Context) -> Result(Visit, people.Refusal) {
  case cookies.session(request, context) {
    Some(session) ->
      emergency.provider(
        context,
        emergency: session.emergency,
        cookie: session.secret,
      )
      |> result.try(people.resume_session(
        context.people,
        _,
        cookie: session.secret,
        unattended: False,
      ))
    None -> Error(people.NotSignedIn)
  }
}

/// Only a browser session can finish connecting an account.
pub fn require_visit(
  request: Request,
  context: Context,
  next: fn(Visit) -> Response,
) -> Response {
  case visit(request, context) {
    Ok(visit) -> next(visit)
    Error(refusal) ->
      api_caller.refused(refusal, context, "connections") |> api_caller.answer
  }
}

fn begin(
  request: Request,
  provider: people.Provider,
  errand: attempt_cookie.Errand,
) -> Response {
  let sent =
    attempt_cookie.lead_away(request, errand, people.sign_in_url(provider, _))
  case sent {
    Ok(response) -> response
    Error(refusal) -> refuse(refusal)
  }
}

fn finish(
  request: Request,
  context: Context,
  provider: people.Provider,
) -> Response {
  case attempt_cookie.kept(request, context) {
    None -> refused_return(request, context, people.AttemptRefused)
    Some(#(attempt_cookie.ForGrant(silent:), attempt)) ->
      finish_grant(request, context, silent, attempt)
    Some(#(attempt_cookie.ForSession, attempt)) ->
      finish_sign_in(request, context, provider, attempt, fn(signed_in) {
        after_sign_in(request, context, signed_in.person.id)
        |> cookies.keep_session(request, context, signed_in.cookie)
      })
    Some(#(attempt_cookie.ForTerminal(challenge), attempt)) ->
      finish_sign_in(request, context, provider, attempt, fn(signed_in) {
        let #(code, command) = case challenge {
          None -> #(cookies.value(signed_in.cookie), "kumonren login")
          Some(challenge) -> #(
            verification.code(request, signed_in.cookie, challenge),
            "kumonren setup verify",
          )
        }
        show_code(request, code, command)
      })
  }
}

fn finish_sign_in(
  request: Request,
  context: Context,
  provider: people.Provider,
  attempt: String,
  signed: fn(people.SignedIn) -> Response,
) -> Response {
  let outcome = {
    use #(attempt, state, code) <- result.try(attempt_cookie.returned(
      request,
      attempt,
    ))
    people.sign_in_company(
      context.people,
      provider,
      door: context.door,
      attempt:,
      state:,
      code:,
      open: fn(named, start) {
        first_administrator.at_sign_in(
          context.database,
          context.people,
          named,
          start,
        )
      },
    )
  }
  case outcome {
    Ok(signed_in) ->
      case emergency.end_after_sign_in(context.database, signed_in.person.id) {
        Ok(Nil) -> signed(signed_in)
        // A sign-in that did not end the emergency does not count.
        Error(failure) -> {
          let _ = people.sign_out(context.people, cookie: signed_in.cookie)
          refused_return(
            request,
            context,
            people.TryAgain(
              "emergency not ended: " <> emergency.failure_to_string(failure),
            ),
          )
        }
      }
    Error(refusal) -> refused_return(request, context, refusal)
  }
}

/// The session is for a program: this browser gets no cookie and shows the
/// session once, for the person to copy. Nobody else sees the answer, so a link
/// from elsewhere gives its sender nothing.
fn show_code(request: Request, code: String, command: String) -> Response {
  let text =
    "Sign-in code for Kumonren in a terminal:\n\n"
    <> code
    <> "\n\nPaste it only into a `"
    <> command
    <> "` that you started yourself."
    <> " Whoever has this code acts as you until the sign-in ends: after 30"
    <> " minutes without use, at the latest after ten hours. Do not send it to"
    <> " anyone.\n"
  wisp.response(200)
  |> wisp.set_header("content-type", "text/plain; charset=utf-8")
  |> wisp.string_body(text)
  |> attempt_cookie.forget(request)
}

fn refused_return(
  request: Request,
  context: Context,
  refusal: people.Refusal,
) -> Response {
  case refusal {
    people.ProviderRefused(..) | people.AttemptRefused ->
      record.refused(context, "sign_in", "sign_in/company")
    // The module records who was not let in; the rest is no decision.
    people.NotSignedIn
    | people.PersonDisabled
    | people.AwaitingApproval
    | people.UnknownPerson
    | people.LocalUser
    | people.TryAgain(_)
    | people.Failed(_) -> Nil
  }
  refuse(refusal) |> attempt_cookie.forget(request)
}

/// Ask silently only after sign-in, so a provider that gives no grant is not
/// asked in a circle. A failure does not interrupt the rest of the sign-in.
fn after_sign_in(
  request: Request,
  context: Context,
  person: String,
) -> Response {
  use address <- connect_run.begin(request, context)
  let done = fn() { lead(request, address) }
  use <- bool.lazy_guard(option.is_none(context.mattermost), done)
  ask_for_grant(request, context, person, silent: True)
  |> option.lazy_unwrap(done)
}

fn lead(request: Request, address: String) -> Response {
  wisp.redirect(address) |> attempt_cookie.forget(request)
}

/// Leads to the provider, unless the person has a grant or withdrew it, or nobody
/// can tell now.
fn ask_for_grant(
  request: Request,
  context: Context,
  person: String,
  silent silent: Bool,
) -> Option(Response) {
  let background = people.background(context.people, context.company)
  let led_away = {
    use wanted <- result.try(background.wants_grant(person))
    use <- bool.guard(!wanted, Ok(None))
    let address_of = case silent {
      True -> background.silent_grant_url
      False -> background.grant_url
    }
    attempt_cookie.lead_away(
      request,
      attempt_cookie.ForGrant(silent:),
      address_of,
    )
    |> result.map(Some)
  }
  case led_away {
    Ok(response) -> response
    Error(refusal) -> {
      log_grant(refusal)
      None
    }
  }
}

/// The person chose this link, so the provider may ask for their consent. A
/// link from elsewhere can lead here too, and cannot undo a withdrawal.
fn begin_grant(request: Request, context: Context) -> Response {
  case visit(request, context) {
    Error(refusal) -> refuse(refusal)
    Ok(visit) ->
      ask_for_grant(request, context, visit.person.id, silent: False)
      |> option.lazy_unwrap(fn() { wisp.redirect(background_path) })
      |> connect_run.clear(request, context)
  }
}

/// The person is signed in, whatever became of the grant.
fn finish_grant(
  request: Request,
  context: Context,
  silent: Bool,
  attempt: String,
) -> Response {
  let kept = {
    use visit <- result.try(visit(request, context))
    use #(attempt, state, code) <- result.try(attempt_cookie.returned(
      request,
      attempt,
    ))
    people.background(context.people, context.company).keep_grant(
      visit.person.id,
      attempt,
      state,
      code,
    )
  }
  let _ = result.map_error(kept, log_grant)
  case silent {
    False -> lead(request, background_path)
    True ->
      case connect_run.read(request, context) {
        Some(_) -> lead(request, connect_run.path)
        None -> lead(request, connect_run.home)
      }
  }
}

fn log_grant(refusal: people.Refusal) -> Nil {
  wisp.log_warning("background grant: " <> string.inspect(refusal))
}

/// The app gets only a code; the detail goes to the log.
fn refuse(refusal: people.Refusal) -> Response {
  case refusal {
    people.NotSignedIn -> wisp.redirect(connect_run.home)
    people.AttemptRefused -> wisp.redirect("/app/?signin=start_again")
    people.ProviderRefused(detail:) -> {
      wisp.log_warning("sign-in refused by the provider: " <> detail)
      wisp.redirect("/app/?signin=refused")
    }
    people.PersonDisabled -> wisp.redirect("/app/?signin=disabled")
    people.AwaitingApproval -> wisp.redirect("/app/?signin=waiting")
    people.TryAgain(detail:) -> {
      wisp.log_warning("sign-in without an answer: " <> detail)
      wisp.redirect("/app/?signin=no_answer")
    }
    people.UnknownPerson | people.LocalUser ->
      reply.defect("people: unexpected refusal")
    people.Failed(detail:) -> reply.defect("people: " <> detail)
  }
}
