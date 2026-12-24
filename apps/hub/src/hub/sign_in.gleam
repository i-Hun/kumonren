//// Sign-in and sign-out of a browser, and the person behind a request.
////
//// A browser has the random secret of its session in a cookie and nothing else.
//// The token of the local user never gets into a cookie.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/http.{Get, Post}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/cookies
import hub/pages
import hub/record
import hub/reply
import people.{type Person, type Visit}
import wisp.{type Request, type Response}

const guest_seconds = 3600

/// Begins the value of the attempt cookie when the browser was sent for the
/// background grant and not for a session.
const for_grant = "grant:"

pub fn handle(request: Request, ctx: Context) -> Response {
  case wisp.path_segments(request), ctx.company {
    ["login"], None -> local(request, ctx)
    ["login", "company"], Some(provider) -> begin(request, ctx, provider)
    ["login", "background"], Some(_) -> begin_grant(request, ctx)
    ["auth", "callback"], Some(provider) -> finish(request, ctx, provider)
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
        | people.UnknownPerson
        | people.LocalUser
        | people.TryAgain(_)
        | people.Failed(_) -> refuse(refusal)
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
        ctx,
        cookies.guest,
        cookies.stamp(form_key, guest_seconds),
        guest_seconds,
      )
    }
  }
}

fn visit(request: Request, ctx: Context) -> Result(Visit, people.Refusal) {
  case cookies.read(request, ctx, cookies.session) {
    Ok(cookie) -> people.resume_session(ctx.people, ctx.company, cookie:)
    Error(Nil) -> Error(people.NotSignedIn)
  }
}

pub fn require_visit(
  request: Request,
  ctx: Context,
  next: fn(Visit) -> Response,
) -> Response {
  case visit(request, ctx) {
    Ok(visit) -> next(visit)
    Error(refusal) -> refuse(refusal)
  }
}

/// The API: whoever has the token acts as the local user.
pub fn require_token(
  request: Request,
  ctx: Context,
  next: fn(Person) -> Response,
) -> Response {
  use <- record.require_token(ctx, request, ctx.access_token, "api")
  next(people.local_user)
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
    cookies.read(request, ctx, cookies.guest) |> result.try(cookies.unstamp)
  case guest {
    Error(Nil) -> bad_form(ctx)
    Ok(form_key) -> {
      use fields <- form(request, ctx, form_key)
      let token = list.key_find(fields, "token") |> result.unwrap("")
      use <- bool.lazy_guard(!matches(token, ctx.access_token), fn() {
        record.refused(ctx, "sign_in", "sign_in/local")
        pages.denied()
      })
      case people.sign_in_local(ctx.people) {
        Ok(signed_in) ->
          wisp.redirect("/") |> keep_session(request, ctx, signed_in)
        Error(refusal) -> refuse(refusal)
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
  case lead_away(request, ctx, "", people.sign_in_url(provider, _)) {
    Ok(response) -> response
    Error(refusal) -> refuse(refusal)
  }
}

/// Sends the browser to the provider with a new attempt, which waits in a cookie
/// behind `mark`.
fn lead_away(
  request: Request,
  ctx: Context,
  mark: String,
  address_of: fn(people.Attempt) -> Result(String, people.Refusal),
) -> Result(Response, people.Refusal) {
  let attempt = people.new_attempt()
  use address <- result.map(address_of(attempt))
  let seconds = people.attempt_seconds
  let value = cookies.stamp(mark <> people.attempt_to_text(attempt), seconds)
  wisp.redirect(address)
  |> cookies.put(request, ctx, cookies.attempt, value, seconds)
}

/// It always leads to the first page: an address from the request would let
/// another site choose where a fresh session goes.
fn finish(
  request: Request,
  ctx: Context,
  provider: people.Provider,
) -> Response {
  use <- wisp.require_method(request, Get)
  let kept =
    cookies.read(request, ctx, cookies.attempt) |> result.try(cookies.unstamp)
  case result.try(kept, string.split_once(_, for_grant)) {
    Ok(#("", attempt)) -> finish_grant(request, ctx, attempt)
    Ok(#(_, _)) | Error(Nil) -> finish_sign_in(request, ctx, provider, kept)
  }
}

fn finish_sign_in(
  request: Request,
  ctx: Context,
  provider: people.Provider,
  attempt: Result(String, Nil),
) -> Response {
  let outcome = {
    use #(attempt, state, code) <- result.try(returned(request, attempt))
    people.sign_in_company(ctx.people, provider, attempt:, state:, code:)
  }
  case outcome {
    Ok(signed_in) ->
      after_sign_in(request, ctx, signed_in.person.id)
      |> keep_session(request, ctx, signed_in)
    Error(refusal) -> {
      case refusal {
        people.ProviderRefused(..) | people.AttemptRefused ->
          record.refused(ctx, "sign_in", "sign_in/company")
        // The module records who was disabled; the rest is no decision.
        people.NotSignedIn
        | people.PersonDisabled
        | people.UnknownPerson
        | people.LocalUser
        | people.TryAgain(_)
        | people.Failed(_) -> Nil
      }
      refuse(refusal) |> forget_attempt(request, ctx)
    }
  }
}

/// The attempt of this browser, the state and the code, or why there is no code.
fn returned(
  request: Request,
  attempt: Result(String, Nil),
) -> Result(#(people.Attempt, String, String), people.Refusal) {
  let query = wisp.get_query(request)
  case
    result.try(attempt, people.attempt_from_text),
    list.key_find(query, "state"),
    list.key_find(query, "code")
  {
    Ok(attempt), Ok(state), Ok(code) -> Ok(#(attempt, state, code))
    Ok(_), Ok(_), Error(Nil) ->
      list.key_find(query, "error")
      |> result.unwrap("")
      |> people.returned_error
      |> Error
    _, _, _ -> Error(people.AttemptRefused)
  }
}

fn forget_attempt(
  response: Response,
  request: Request,
  ctx: Context,
) -> Response {
  cookies.put(response, request, ctx, cookies.attempt, "", 0)
}

fn keep_session(
  response: Response,
  request: Request,
  ctx: Context,
  signed_in: people.SignedIn,
) -> Response {
  let seconds = people.session_seconds
  cookies.put(
    response,
    request,
    ctx,
    cookies.session,
    signed_in.cookie,
    seconds,
  )
}

/// A surface that works without a browser needs a grant. It is asked for here,
/// where the provider answers without a word to the person, and nowhere else by
/// itself: so a provider that gives none is not asked in a circle.
fn after_sign_in(request: Request, ctx: Context, person: String) -> Response {
  let home = fn() { wisp.redirect("/") |> forget_attempt(request, ctx) }
  use <- bool.lazy_guard(option.is_none(ctx.mattermost), home)
  result.lazy_unwrap(ask_for_grant(request, ctx, person), home)
}

/// Leads to the provider, unless the person has a grant or withdrew it.
fn ask_for_grant(
  request: Request,
  ctx: Context,
  person: String,
) -> Result(Response, Nil) {
  let background = people.background(ctx.people, ctx.company)
  use wanted <- result.try(
    background.wants_grant(person) |> result.map_error(log_grant),
  )
  use <- bool.guard(!wanted, Error(Nil))
  lead_away(request, ctx, for_grant, background.grant_url)
  |> result.map_error(log_grant)
}

/// The link of the page about work without a browser. A link from elsewhere can
/// lead here too, and cannot undo a withdrawal.
fn begin_grant(request: Request, ctx: Context) -> Response {
  use <- wisp.require_method(request, Get)
  use visit <- require_visit(request, ctx)
  ask_for_grant(request, ctx, visit.person.id)
  |> result.lazy_unwrap(fn() { wisp.redirect("/background") })
}

/// The person is signed in, whatever became of the grant.
fn finish_grant(request: Request, ctx: Context, attempt: String) -> Response {
  let kept = {
    use visit <- result.try(visit(request, ctx))
    use #(attempt, state, code) <- result.try(returned(request, Ok(attempt)))
    people.background(ctx.people, ctx.company).keep_grant(
      visit.person.id,
      attempt,
      state,
      code,
    )
  }
  let _ = result.map_error(kept, log_grant)
  wisp.redirect("/") |> forget_attempt(request, ctx)
}

fn log_grant(refusal: people.Refusal) -> Nil {
  wisp.log_warning("background grant: " <> string.inspect(refusal))
}

/// It works also when the provider gives no answer: only the form key needs the
/// session, and it comes from the cookie.
fn sign_out(request: Request, ctx: Context) -> Response {
  case cookies.read(request, ctx, cookies.session) {
    Error(Nil) -> wisp.redirect("/")
    Ok(cookie) -> {
      use _ <- form(request, ctx, people.form_key(cookie))
      case people.sign_out(ctx.people, cookie:) {
        Ok(Nil) ->
          wisp.redirect("/")
          |> cookies.put(request, ctx, cookies.session, "", 0)
        Error(refusal) -> refuse(refusal)
      }
    }
  }
}

/// The page says what the person can do; the detail goes to the log.
fn refuse(refusal: people.Refusal) -> Response {
  case refusal {
    people.NotSignedIn -> pages.denied()
    people.AttemptRefused -> pages.sign_in_failed(pages.StartAgain)
    people.ProviderRefused(detail:) -> {
      wisp.log_warning("sign-in refused by the provider: " <> detail)
      pages.sign_in_failed(pages.ProviderRefused)
    }
    people.PersonDisabled -> pages.sign_in_failed(pages.PersonDisabled)
    people.TryAgain(detail:) -> {
      wisp.log_warning("sign-in without an answer: " <> detail)
      pages.sign_in_failed(pages.NoAnswer)
    }
    people.UnknownPerson | people.LocalUser ->
      reply.defect("people: unexpected refusal")
    people.Failed(detail:) -> reply.defect("people: " <> detail)
  }
}

fn matches(a: String, b: String) -> Bool {
  crypto.secure_compare(<<a:utf8>>, <<b:utf8>>)
}
