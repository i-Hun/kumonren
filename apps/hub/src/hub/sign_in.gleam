//// Sign-in and sign-out of a browser, and the person behind a request.
////
//// A browser has the random secret of its session in a cookie and nothing else.
//// The token of the local user never gets into a cookie.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/http.{Get, Post}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/attempt_cookie
import hub/connect_run
import hub/context.{type Context}
import hub/cookies
import hub/first_administrator
import hub/pages
import hub/record
import hub/reply
import people.{type Visit}
import wisp.{type Request, type Response}

/// Holds the form key of the page where the local user signs in.
const guest_cookie = "kumoren_guest"

const guest_seconds = 3600

/// Where the new interface sends a person of a company. The return leads back
/// to it.
pub const app_path = "/login/company?to=app"

/// Serves the paths of sign-in and sign-out that this installation has.
pub fn handle(request: Request, ctx: Context) -> Response {
  case wisp.path_segments(request), ctx.company {
    ["login"], None -> local(request, ctx)
    ["login", "company"], Some(provider) -> begin(request, ctx, provider)
    ["login", "background"], Some(_) -> begin_grant(request, ctx)
    path, Some(provider) if path == ctx.callback_path ->
      finish(request, ctx, provider)
    ["logout"], _ -> sign_out(request, ctx)
    _, _ -> wisp.not_found()
  }
}

/// The first page: a browser without a session is invited to sign in.
pub fn greet(
  request: Request,
  ctx: Context,
  next: fn(Visit) -> Response,
) -> Response {
  case visit(request, ctx) {
    Ok(visit) -> next(visit)
    Error(refusal) ->
      case refusal {
        people.NotSignedIn -> invite(request, ctx)
        people.AttemptRefused
        | people.ProviderRefused(_)
        | people.PersonDisabled
        | people.AwaitingApproval
        | people.UnknownPerson
        | people.LocalUser
        | people.TryAgain(_)
        | people.Failed(_) -> refuse(ctx, refusal)
      }
  }
}

fn invite(request: Request, ctx: Context) -> Response {
  case ctx.company {
    Some(_) -> pages.company_login()
    None -> {
      let form_key = crypto.strong_random_bytes(32) |> bit_array.base16_encode
      pages.local_login(form_key)
      |> cookies.put(
        request,
        cookies.LocalUser,
        guest_cookie,
        attempt_cookie.stamp(form_key, guest_seconds),
        guest_seconds,
      )
    }
  }
}

fn visit(request: Request, ctx: Context) -> Result(Visit, people.Refusal) {
  case cookies.session(request, ctx) {
    Some(cookie) -> people.resume_session(ctx.people, ctx.company, cookie:)
    None -> Error(people.NotSignedIn)
  }
}

/// For a page that needs a session. Without one the person sees how to sign in.
pub fn require_visit(
  request: Request,
  ctx: Context,
  next: fn(Visit) -> Response,
) -> Response {
  case visit(request, ctx) {
    Ok(visit) -> next(visit)
    Error(refusal) -> refuse(ctx, refusal)
  }
}

/// A form that this browser got from us, and no other site.
pub fn form(
  request: Request,
  ctx: Context,
  form_key: String,
  next: fn(List(#(String, String))) -> Response,
) -> Response {
  use <- wisp.require_method(request, Post)
  use <- wisp.require_content_type(request, "application/x-www-form-urlencoded")
  use data <- wisp.require_form(request)
  let given = list.key_find(data.values, "csrf") |> result.unwrap("")
  use <- bool.lazy_guard(!matches(given, form_key), fn() { bad_form(ctx) })
  next(data.values)
}

fn local(request: Request, ctx: Context) -> Response {
  let guest =
    cookies.signed(request, ctx, guest_cookie)
    |> option.then(attempt_cookie.unstamp)
  case guest {
    None -> bad_form(ctx)
    Some(form_key) -> {
      use fields <- form(request, ctx, form_key)
      let token = list.key_find(fields, "token") |> result.unwrap("")
      use <- bool.lazy_guard(!matches(token, ctx.access_token), fn() {
        record.refused(ctx, "sign_in", "sign_in/local")
        pages.denied()
      })
      case people.sign_in_local(ctx.people) {
        Ok(signed_in) ->
          wisp.redirect("/")
          |> cookies.keep_session(request, ctx, signed_in.cookie)
        Error(refusal) -> refuse(ctx, refusal)
      }
    }
  }
}

fn bad_form(ctx: Context) -> Response {
  record.refused(ctx, "form.refused", "form")
  wisp.html_response("Invalid form", 403)
}

/// A link and not a form: the policy of our pages lets no form lead away.
fn begin(
  request: Request,
  ctx: Context,
  provider: people.Provider,
) -> Response {
  use <- wisp.require_method(request, Get)
  let home = case list.key_find(wisp.get_query(request), "to") {
    Ok("app") -> attempt_cookie.NewInterface
    Ok(_) | Error(Nil) -> attempt_cookie.OldPages
  }
  let sent =
    attempt_cookie.lead_away(
      request,
      attempt_cookie.ForSession,
      home,
      people.sign_in_url(provider, _),
    )
  case sent {
    Ok(response) -> response
    Error(refusal) -> refuse(ctx, refusal)
  }
}

/// It leads to the first page of the interface that began.
fn finish(
  request: Request,
  ctx: Context,
  provider: people.Provider,
) -> Response {
  use <- wisp.require_method(request, Get)
  case attempt_cookie.kept(request, ctx) {
    #(attempt_cookie.ForGrant, home, attempt) ->
      finish_grant(request, ctx, home, attempt)
    #(attempt_cookie.ForSession, home, attempt) ->
      finish_sign_in(request, ctx, provider, home, attempt)
  }
}

fn finish_sign_in(
  request: Request,
  ctx: Context,
  provider: people.Provider,
  home: attempt_cookie.Home,
  attempt: Option(String),
) -> Response {
  let outcome = {
    use #(attempt, state, code) <- result.try(attempt_cookie.returned(
      request,
      attempt,
    ))
    people.sign_in_company(
      ctx.people,
      provider,
      door: ctx.door,
      attempt:,
      state:,
      code:,
    )
    |> result.try(first_administrator.at_sign_in(
      ctx.db,
      ctx.people,
      ctx.door,
      _,
    ))
  }
  case outcome {
    Ok(signed_in) ->
      after_sign_in(request, ctx, home, signed_in.person.id)
      |> connect_run.begin(request, ctx, home)
      |> cookies.keep_session(request, ctx, signed_in.cookie)
    Error(refusal) -> {
      case refusal {
        people.ProviderRefused(..) | people.AttemptRefused ->
          record.refused(ctx, "sign_in", "sign_in/company")
        // The module records who was not let in; the rest is no decision.
        people.NotSignedIn
        | people.PersonDisabled
        | people.AwaitingApproval
        | people.UnknownPerson
        | people.LocalUser
        | people.TryAgain(_)
        | people.Failed(_) -> Nil
      }
      refuse(ctx, refusal) |> attempt_cookie.forget(request)
    }
  }
}

/// A surface that works without a browser needs a grant. It is asked for here,
/// where the provider answers without a word to the person, and nowhere else by
/// itself: so a provider that gives none is not asked in a circle.
fn after_sign_in(
  request: Request,
  ctx: Context,
  home: attempt_cookie.Home,
  person: String,
) -> Response {
  let done = fn() {
    let accounts = connect_run.is_possible(ctx)
    lead(request, connect_run.after(accounts, home))
  }
  use <- bool.lazy_guard(option.is_none(ctx.mattermost), done)
  let background = people.background(ctx.people, ctx.company)
  ask_for_grant(request, background, person, home, background.silent_grant_url)
  |> option.lazy_unwrap(done)
}

fn lead(request: Request, address: String) -> Response {
  wisp.redirect(address) |> attempt_cookie.forget(request)
}

/// Leads to the provider, unless the person has a grant or withdrew it, or nobody
/// can tell now.
fn ask_for_grant(
  request: Request,
  background: people.Background,
  person: String,
  home: attempt_cookie.Home,
  address_of: fn(people.Attempt) -> Result(String, people.Refusal),
) -> Option(Response) {
  let led_away = {
    use wanted <- result.try(background.wants_grant(person))
    use <- bool.guard(!wanted, Ok(None))
    attempt_cookie.lead_away(request, attempt_cookie.ForGrant, home, address_of)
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

/// The link of the page about work without a browser. The person chose it, so the
/// provider may ask them for their consent. A link from elsewhere can lead here
/// too, and cannot undo a withdrawal.
fn begin_grant(request: Request, ctx: Context) -> Response {
  use <- wisp.require_method(request, Get)
  use visit <- require_visit(request, ctx)
  let background = people.background(ctx.people, ctx.company)
  // The page that the person chose this on, where they return.
  let #(home, page) = case list.key_find(wisp.get_query(request), "to") {
    Ok("app") -> #(attempt_cookie.AwayPage, "/app/background")
    Ok(_) | Error(Nil) -> #(attempt_cookie.OldPages, "/background")
  }
  ask_for_grant(
    request,
    background,
    visit.person.id,
    home,
    background.grant_url,
  )
  |> option.lazy_unwrap(fn() { wisp.redirect(page) })
  // The way back ends at the first page.
  |> connect_run.clear(request, ctx)
}

/// The person is signed in, whatever became of the grant.
fn finish_grant(
  request: Request,
  ctx: Context,
  home: attempt_cookie.Home,
  attempt: Option(String),
) -> Response {
  let kept = {
    use visit <- result.try(visit(request, ctx))
    use #(attempt, state, code) <- result.try(attempt_cookie.returned(
      request,
      attempt,
    ))
    people.background(ctx.people, ctx.company).keep_grant(
      visit.person.id,
      attempt,
      state,
      code,
    )
  }
  let _ = result.map_error(kept, log_grant)
  // There is no run when the person asked for the grant alone.
  let accounts = connect_run.read(request, ctx) |> option.is_some
  lead(request, connect_run.after(accounts, home))
}

fn log_grant(refusal: people.Refusal) -> Nil {
  wisp.log_warning("background grant: " <> string.inspect(refusal))
}

/// It works also when the provider gives no answer: only the form key needs the
/// session, and it comes from the cookie.
fn sign_out(request: Request, ctx: Context) -> Response {
  case cookies.session(request, ctx) {
    None -> wisp.redirect("/")
    Some(cookie) -> {
      use _ <- form(request, ctx, people.form_key(cookie))
      case people.sign_out(ctx.people, cookie:) {
        Ok(Nil) ->
          wisp.redirect("/")
          |> cookies.clear_session(request, ctx)
        Error(refusal) -> refuse(ctx, refusal)
      }
    }
  }
}

/// The page says what the person can do; the detail goes to the log.
fn refuse(ctx: Context, refusal: people.Refusal) -> Response {
  case refusal {
    people.NotSignedIn -> pages.denied()
    people.AttemptRefused -> failed(ctx, pages.StartAgain)
    people.ProviderRefused(detail:) -> {
      wisp.log_warning("sign-in refused by the provider: " <> detail)
      failed(ctx, pages.ProviderRefused)
    }
    people.PersonDisabled -> failed(ctx, pages.PersonDisabled)
    people.AwaitingApproval -> failed(ctx, pages.AwaitingApproval)
    people.TryAgain(detail:) -> {
      wisp.log_warning("sign-in without an answer: " <> detail)
      failed(ctx, pages.NoAnswer)
    }
    people.UnknownPerson | people.LocalUser ->
      reply.defect("people: unexpected refusal")
    people.Failed(detail:) -> reply.defect("people: " <> detail)
  }
}

fn failed(ctx: Context, failure: pages.Failure) -> Response {
  case ctx.web_ui {
    None -> pages.sign_in_failed(failure)
    Some(_) -> {
      let code = case failure {
        pages.StartAgain -> "start_again"
        pages.ProviderRefused -> "refused"
        pages.PersonDisabled -> "disabled"
        pages.AwaitingApproval -> "waiting"
        pages.NoAnswer -> "no_answer"
      }
      wisp.redirect("/app/?signin=" <> code)
    }
  }
}

fn matches(a: String, b: String) -> Bool {
  crypto.secure_compare(<<a:utf8>>, <<b:utf8>>)
}
