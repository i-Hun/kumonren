//// Sign-in and sign-out of a browser, and the person behind a request.
////
//// A browser has the random secret of its session in a cookie and nothing else.
//// The token of the local user never gets into a cookie.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/http.{Get, Post}
import gleam/http/request.{Request}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/context.{type Context}
import hub/first_administrator
import hub/pages
import hub/record
import hub/reply
import people.{type Person, type Visit}
import wisp.{type Request, type Response}

const session_cookie = "kumoren"

const attempt_cookie = "kumoren_attempt"

/// Holds the form key of the page where the local user signs in.
const guest_cookie = "kumoren_guest"

const guest_seconds = 3600

pub fn handle(request: Request, ctx: Context) -> Response {
  case wisp.path_segments(request), ctx.company {
    ["login"], None -> local(request, ctx)
    ["login", "company"], Some(provider) -> begin(request, provider)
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
        | people.AwaitingApproval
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
      |> put(
        request,
        False,
        guest_cookie,
        stamp(form_key, guest_seconds),
        guest_seconds,
      )
    }
  }
}

fn visit(request: Request, ctx: Context) -> Result(Visit, people.Refusal) {
  case cookie(request, ctx, session_cookie, wisp.PlainText) {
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
    cookie(request, ctx, guest_cookie, wisp.Signed) |> result.try(unstamp)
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
        Ok(signed_in) -> welcome(request, ctx, signed_in)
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
fn begin(request: Request, provider: people.Provider) -> Response {
  use <- wisp.require_method(request, Get)
  let attempt = people.new_attempt()
  case people.sign_in_url(provider, attempt) {
    Ok(address) -> {
      let value = stamp(people.attempt_to_text(attempt), people.attempt_seconds)
      wisp.redirect(address)
      |> put(request, True, attempt_cookie, value, people.attempt_seconds)
    }
    Error(refusal) -> refuse(refusal)
  }
}

/// It always leads to the first page: an address from the request would let
/// another site choose where a fresh session goes.
fn finish(
  request: Request,
  ctx: Context,
  provider: people.Provider,
) -> Response {
  use <- wisp.require_method(request, Get)
  let query = wisp.get_query(request)
  let attempt =
    cookie(request, ctx, attempt_cookie, wisp.Signed)
    |> result.try(unstamp)
    |> result.try(people.attempt_from_text)
  let outcome = case
    attempt,
    list.key_find(query, "state"),
    list.key_find(query, "code")
  {
    Ok(attempt), Ok(state), Ok(code) ->
      people.sign_in_company(
        ctx.people,
        provider,
        door: ctx.door,
        attempt:,
        state:,
        code:,
      )
      |> result.try(with_first_administrator(ctx, _))
    Ok(_), Ok(_), Error(Nil) ->
      list.key_find(query, "error")
      |> result.unwrap("")
      |> people.returned_error
      |> Error
    _, _, _ -> Error(people.AttemptRefused)
  }
  case outcome {
    Ok(signed_in) -> welcome(request, ctx, signed_in)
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
      refuse(refusal)
    }
  }
  |> put(request, True, attempt_cookie, "", 0)
}

/// Appoints the person whom the installation names, at their sign-in: before it
/// nobody knows their id. Without a clear answer they get no session, so the next
/// sign-in tries again.
fn with_first_administrator(
  ctx: Context,
  signed_in: people.SignedIn,
) -> Result(people.SignedIn, people.Refusal) {
  let person = signed_in.person
  use <- bool.guard(
    ctx.door.first_administrator != Some(person.subject),
    Ok(signed_in),
  )
  case first_administrator.appoint(ctx.db, person.id) {
    Ok(Nil) | Error(first_administrator.AdministratorExists) -> Ok(signed_in)
    Error(first_administrator.NotActive) ->
      without_session(ctx, signed_in, people.TryAgain, "not active")
    Error(first_administrator.NoAnswer(detail:)) ->
      without_session(ctx, signed_in, people.TryAgain, detail)
    Error(first_administrator.Defect(detail:)) ->
      without_session(ctx, signed_in, people.Failed, detail)
  }
}

fn without_session(
  ctx: Context,
  signed_in: people.SignedIn,
  refusal: fn(String) -> people.Refusal,
  detail: String,
) -> Result(people.SignedIn, people.Refusal) {
  case people.sign_out(ctx.people, cookie: signed_in.cookie) {
    Ok(Nil) -> Nil
    // Nobody gets its cookie, so it ends by itself.
    Error(refusal) ->
      wisp.log_error("session not ended: " <> string.inspect(refusal))
  }
  Error(refusal("first administrator: " <> detail))
}

fn welcome(
  request: Request,
  ctx: Context,
  signed_in: people.SignedIn,
) -> Response {
  wisp.redirect("/")
  |> put(
    request,
    option.is_some(ctx.company),
    session_cookie,
    signed_in.cookie,
    people.session_seconds,
  )
}

/// It works also when the provider gives no answer: only the form key needs the
/// session, and it comes from the cookie.
fn sign_out(request: Request, ctx: Context) -> Response {
  case cookie(request, ctx, session_cookie, wisp.PlainText) {
    Error(Nil) -> wisp.redirect("/")
    Ok(cookie) -> {
      use _ <- form(request, ctx, people.form_key(cookie))
      case people.sign_out(ctx.people, cookie:) {
        Ok(Nil) ->
          wisp.redirect("/")
          |> put(request, option.is_some(ctx.company), session_cookie, "", 0)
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
    people.AwaitingApproval -> pages.sign_in_failed(pages.AwaitingApproval)
    people.TryAgain(detail:) -> {
      wisp.log_warning("sign-in without an answer: " <> detail)
      pages.sign_in_failed(pages.NoAnswer)
    }
    people.UnknownPerson | people.LocalUser ->
      reply.defect("people: unexpected refusal")
    people.Failed(detail:) -> reply.defect("people: " <> detail)
  }
}

/// With a company the hub is behind HTTPS, and `__Host-` makes the browser refuse
/// a cookie that another host of the same domain planted. The local user may come
/// through plain HTTP on this computer, where browsers take no such cookie.
fn put(
  response: Response,
  request: Request,
  company: Bool,
  name: String,
  value: String,
  seconds: Int,
) -> Response {
  let security = case name == session_cookie {
    True -> wisp.PlainText
    False -> wisp.Signed
  }
  case company {
    True ->
      wisp.set_cookie(
        response,
        Request(..request, scheme: http.Https),
        "__Host-" <> name,
        value,
        security,
        seconds,
      )
    False -> wisp.set_cookie(response, request, name, value, security, seconds)
  }
}

fn cookie(
  request: Request,
  ctx: Context,
  name: String,
  security: wisp.Security,
) -> Result(String, Nil) {
  case ctx.company {
    Some(_) -> wisp.get_cookie(request, "__Host-" <> name, security)
    None -> wisp.get_cookie(request, name, security)
  }
}

/// The end of a signed value is inside it: a browser may keep a cookie longer.
fn stamp(value: String, seconds: Int) -> String {
  int.to_string(now() + seconds) <> ":" <> value
}

fn unstamp(text: String) -> Result(String, Nil) {
  use #(end, value) <- result.try(string.split_once(text, ":"))
  use end <- result.try(int.parse(end))
  case end > now() {
    True -> Ok(value)
    False -> Error(Nil)
  }
}

fn now() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds
}

fn matches(a: String, b: String) -> Bool {
  crypto.secure_compare(<<a:utf8>>, <<b:utf8>>)
}
