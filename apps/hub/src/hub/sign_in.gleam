//// Sign-in at the provider of a company and the way back from the provider.
//// The browser returns to the app. No address in a request chooses where a
//// fresh session goes.

import gleam/bool
import gleam/http.{Get}
import gleam/http/response
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/api_caller
import hub/attempt_cookie
import hub/connect_run
import hub/context.{type Context}
import hub/cookies
import hub/emergency
import hub/record
import hub/reply
import hub/setup/verification
import hub/sign_in_ways
import people.{type Visit}
import people_background as away
import sign_in_providers
import wisp.{type Request, type Response}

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
    ["login", "company"], Some(first) ->
      begin(request, context, first, attempt_cookie.ForSession)
    ["login", "terminal"], Some(first) ->
      case verification.challenge(request) {
        Ok(None) -> {
          use <- choice(request, context, first)
          begin(request, context, first, attempt_cookie.ForTerminal(None))
        }
        // The first administrator comes from the provider of the environment.
        Ok(challenge) ->
          begin(request, context, first, attempt_cookie.ForTerminal(challenge))
        Error(verification.InvalidProof) ->
          reply.problem("invalid_setup_challenge", 400)
      }
    ["login", "background"], Some(_) -> begin_grant(request, context)
    path, Some(first) if path == context.callback_path ->
      finish(request, context, first)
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

/// The address in a terminal names no provider. With several of them the
/// sign-in page of the app asks.
fn choice(
  request: Request,
  context: Context,
  first: people.Provider,
  next: fn() -> Response,
) -> Response {
  let named = list.key_find(wisp.get_query(request), "provider")
  use <- bool.lazy_guard(result.is_ok(named), next)
  case sign_in_ways.others(context, first) {
    Ok([]) -> next()
    Ok([_, ..]) -> wisp.redirect("/app/?signin=terminal")
    Error(refusal) -> refuse(refusal)
  }
}

/// The provider in the address, or the one of the environment.
fn begin(
  request: Request,
  context: Context,
  first: people.Provider,
  errand: attempt_cookie.Errand,
) -> Response {
  let name =
    list.key_find(wisp.get_query(request), "provider") |> result.unwrap("")
  let sent = {
    use way <- result.try(sign_in_ways.named(context, first, name))
    attempt_cookie.lead_away(
      request,
      errand,
      at: way.name,
      to: people.sign_in_url(way.provider, _),
    )
  }
  case sent {
    Ok(response) -> response
    Error(refusal) -> refuse(refusal)
  }
}

fn finish(
  request: Request,
  context: Context,
  first: people.Provider,
) -> Response {
  case attempt_cookie.kept(request, context) {
    None -> refused_return(request, context, people.AttemptRefused)
    Some(attempt_cookie.Kept(attempt_cookie.ForGrant(silent:), _, attempt)) ->
      finish_grant(request, context, first, silent, attempt)
    Some(attempt_cookie.Kept(attempt_cookie.ForSession, at, attempt)) ->
      finish_sign_in(request, context, first, at, attempt, fn(signed_in) {
        after_sign_in(request, context, signed_in.person)
        |> cookies.keep_session(request, context, signed_in.cookie)
      })
    Some(attempt_cookie.Kept(attempt_cookie.ForTerminal(challenge), at, attempt)) ->
      finish_sign_in(request, context, first, at, attempt, fn(signed_in) {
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
  first: people.Provider,
  at: String,
  attempt: String,
  signed: fn(people.SignedIn) -> Response,
) -> Response {
  let outcome = {
    use #(attempt, state, code) <- result.try(attempt_cookie.returned(
      request,
      attempt,
    ))
    // Only the cookie says which provider the browser left for, so a code never
    // goes to another one.
    use way <- result.try(sign_in_ways.named(context, first, at))
    use Nil <- result.try(from_its_issuer(request, way))
    people.sign_in_company(
      context.people,
      way.provider,
      door: way.door,
      attempt:,
      state:,
      code:,
      open: fn(named, start) {
        use database, store <- emergency.company_sign_in(
          context.database,
          context.people,
        )
        sign_in_ways.open(way, database, store, named, start)
      },
    )
  }
  case outcome {
    Ok(signed_in) -> signed(signed_in)
    Error(refusal) -> refused_return(request, context, refusal)
  }
}

/// A provider that says who answers (RFC 9207) must be the one that was asked.
/// The one of the environment is taken as before there were others.
fn from_its_issuer(
  request: Request,
  way: sign_in_ways.Way,
) -> Result(Nil, people.Refusal) {
  let issuer = sign_in_providers.issuer(way.provider)
  case list.key_find(wisp.get_query(request), "iss") {
    Ok(other) if way.name != "" && other != issuer ->
      Error(people.AttemptRefused)
    Ok(_) | Error(Nil) -> Ok(Nil)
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
  person: people.Person,
) -> Response {
  use address <- connect_run.begin(request, context)
  let done = fn() { lead(request, address) }
  use <- bool.lazy_guard(context.chats == [], done)
  ask_for_grant(request, context, person, silent: True)
  |> option.lazy_unwrap(done)
}

fn lead(request: Request, address: String) -> Response {
  wisp.redirect(address) |> attempt_cookie.forget(request)
}

/// Leads to the provider, unless the person has a grant that opens or withdrew
/// it, or nobody can tell now.
fn ask_for_grant(
  request: Request,
  context: Context,
  person: people.Person,
  silent silent: Bool,
) -> Option(Response) {
  let led_away = {
    use provider <- result.try(own_provider(context.company, person))
    use wanted <- result.try(away.wants_grant(
      context.people,
      provider,
      person.id,
    ))
    use <- bool.guard(!wanted, Ok(None))
    attempt_cookie.lead_away(
      request,
      attempt_cookie.ForGrant(silent:),
      at: "",
      to: away.grant_url(provider, _, silent:),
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

/// A grant is asked for where the person signs in.
fn own_provider(
  first: Option(people.Provider),
  person: people.Person,
) -> Result(Option(people.Provider), people.Refusal) {
  case first {
    None -> Ok(None)
    Some(first) -> sign_in_providers.of_issuer(first, person.issuer)
  }
}

/// The person chose this link, so the provider may ask for their consent. A
/// link from elsewhere can lead here too, and cannot undo a withdrawal.
fn begin_grant(request: Request, context: Context) -> Response {
  case visit(request, context) {
    Error(refusal) -> refuse(refusal)
    Ok(visit) ->
      ask_for_grant(request, context, visit.person, silent: False)
      |> option.lazy_unwrap(fn() { wisp.redirect(background_path) })
      |> connect_run.clear(request, context)
  }
}

/// The person is signed in, whatever became of the grant.
fn finish_grant(
  request: Request,
  context: Context,
  first: people.Provider,
  silent: Bool,
  attempt: String,
) -> Response {
  let kept = {
    use visit <- result.try(visit(request, context))
    use #(attempt, state, code) <- result.try(attempt_cookie.returned(
      request,
      attempt,
    ))
    use provider <- result.try(own_provider(Some(first), visit.person))
    away.keep_grant(
      context.people,
      provider,
      visit.person.id,
      attempt,
      state,
      code,
      keeping: sign_in_ways.keep_grant(context, first, visit.person.issuer, _),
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
