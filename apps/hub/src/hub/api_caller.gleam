//// Who sends a request to the public API, for the routes of Wisp and for the
//// event stream of Mist. A request with an `authorization` header is judged by
//// its token or API key alone, any other one by the session cookie of the
//// browser.

import api_keys
import gleam/bool
import gleam/crypto
import gleam/http.{Get, Head}
import gleam/http/request.{type Request as HttpRequest}
import gleam/http/response
import gleam/int
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/cookies
import hub/key_caller.{type Refused, Limited, Refused}
import hub/key_principal
import hub/record
import hub/reply
import people.{type Person, type Visit}
import wisp.{type Request, type Response}

/// The header with the form key of a session. A page of another site can make a
/// browser send the cookie, but it cannot know the key.
pub const form_key_header = "x-form-key"

pub type Caller {
  /// Whoever has the token acts as the local user.
  TokenHolder
  Browser(visit: Visit, cookie: String)
  /// A script or service: it acts as the principal of its key.
  Automation(key: api_keys.Key)
}

/// What a request shows. The session of the cookie is not checked yet.
pub type Shown {
  Token
  Cookie(cookie: String)
  /// An API key, not checked yet.
  Secret(secret: String)
}

pub fn person(caller: Caller) -> Person {
  case caller {
    TokenHolder -> people.local_user
    Browser(visit:, ..) -> visit.person
    Automation(key:) ->
      people.Person(
        id: api_keys.principal(key),
        issuer: key_principal.issuer,
        subject: key.id,
        name: key.name,
      )
  }
}

/// The caller of a request that may go on. A refusal is recorded under
/// `target`.
pub fn admit(
  request: HttpRequest(body),
  context: Context,
  target: String,
) -> Result(Caller, Refused) {
  use shown <- result.try(shown(request, context, target))
  case shown {
    Secret(secret:) ->
      key_caller.admit(request, context, target, secret)
      |> result.map(Automation)
    Token -> Ok(TokenHolder)
    Cookie(cookie:) -> {
      use visit <- result.try(
        people.resume_session(context.people, context.company, cookie:)
        |> result.map_error(refused(_, context, target)),
      )
      use Nil <- result.map(check_form_key(
        request,
        context,
        target,
        visit.form_key,
      ))
      Browser(visit:, cookie:)
    }
  }
}

pub fn require(
  request: Request,
  context: Context,
  next: fn(Caller) -> Response,
) -> Response {
  case admit(request, context, "api") {
    Ok(caller) -> next(caller)
    Error(refused) -> answer(refused)
  }
}

pub fn answer(refused: Refused) -> Response {
  case refused {
    Refused(status:, code:) -> reply.problem(code, status)
    Limited(retry_after:) ->
      reply.problem("rate_limited", 429)
      |> response.set_header("retry-after", int.to_string(retry_after))
  }
}

pub fn shown(
  request: HttpRequest(body),
  context: Context,
  target: String,
) -> Result(Shown, Refused) {
  case request.get_header(request, "authorization") {
    Ok(_) ->
      case
        reply.has_token(request, context.access_token),
        reply.bearer(request)
      {
        True, _ -> Ok(Token)
        False, Ok(secret) ->
          case string.starts_with(secret, api_keys.prefix) {
            True -> Ok(Secret(secret))
            False -> Error(unauthorized(context, target))
          }
        False, Error(Nil) -> Error(unauthorized(context, target))
      }
    Error(Nil) ->
      cookies.session(request, context)
      |> result.map(Cookie)
      |> result.map_error(fn(_) { unauthorized(context, target) })
  }
}

/// Only reading needs no form key.
pub fn check_form_key(
  request: HttpRequest(body),
  context: Context,
  target: String,
  form_key: String,
) -> Result(Nil, Refused) {
  let reads = request.method == Get || request.method == Head
  use <- bool.guard(reads, Ok(Nil))
  let given = request.get_header(request, form_key_header) |> result.unwrap("")
  case crypto.secure_compare(<<given:utf8>>, <<form_key:utf8>>) {
    True -> Ok(Nil)
    False -> {
      record.refused(context, "form.refused", target)
      Error(Refused(403, "invalid_form_key"))
    }
  }
}

/// May an answer that stays open go on. An error says nothing about it: ask
/// again, and send nothing until then.
pub fn still_admitted(context: Context, caller: Caller) -> Result(Bool, Nil) {
  case caller {
    TokenHolder -> Ok(True)
    Automation(key:) -> key_caller.still_admitted(context, key)
    Browser(cookie:, ..) ->
      case people.session_holds(context.people, context.company, cookie:) {
        Ok(holds) -> Ok(holds)
        Error(refusal) ->
          case refusal {
            people.TryAgain(_) -> Error(Nil)
            people.NotSignedIn
            | people.AttemptRefused
            | people.ProviderRefused(_)
            | people.PersonDisabled
            | people.UnknownPerson
            | people.LocalUser
            | people.Failed(_) -> {
              defect(refusal)
              Ok(False)
            }
          }
      }
  }
}

fn unauthorized(context: Context, target: String) -> Refused {
  record.refused(context, "token.refused", target)
  Refused(401, "unauthorized")
}

/// The code says what the client can do; the detail goes to the log.
pub fn refused(
  refusal: people.Refusal,
  context: Context,
  target: String,
) -> Refused {
  case refusal {
    people.NotSignedIn -> unauthorized(context, target)
    people.TryAgain(detail:) -> {
      wisp.log_warning("session without an answer: " <> detail)
      Refused(503, "try_again")
    }
    people.AttemptRefused
    | people.ProviderRefused(_)
    | people.PersonDisabled
    | people.UnknownPerson
    | people.LocalUser
    | people.Failed(_) -> {
      defect(refusal)
      Refused(500, "internal")
    }
  }
}

fn defect(refusal: people.Refusal) -> Nil {
  wisp.log_error("people: " <> string.inspect(refusal))
}
