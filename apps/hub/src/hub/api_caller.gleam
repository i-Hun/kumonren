//// Who sends a request to the public API, for the routes of Wisp and for the
//// event stream of Mist. A request with an `authorization` header is judged by
//// its token alone, any other one by the session cookie of the browser.

import gleam/bool
import gleam/crypto
import gleam/http.{Get, Head}
import gleam/http/request.{type Request as HttpRequest}
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/cookies
import hub/record
import hub/reply
import people.{type Person, type Visit}
import wisp.{type Request, type Response}

/// The header with the form key of a session. A page of another site can make a
/// browser send the cookie, but it cannot know the key.
pub const form_key_header = "x-form-key"

/// A request that was let in, and by what.
pub type Caller {
  /// Whoever has the token acts as the local user.
  TokenHolder
  Browser(visit: Visit, cookie: String)
}

/// Why a request is not served: the status and the code of the answer.
pub type Refused {
  Refused(status: Int, code: String)
}

/// What a request shows. The session of the cookie is not checked yet.
pub type Shown {
  Token
  Cookie(cookie: String)
}

/// Whom the request is for. The holder of the token is the local user.
pub fn person(caller: Caller) -> Person {
  case caller {
    TokenHolder -> people.local_user
    Browser(visit:, ..) -> visit.person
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

/// Lets the request through to `next`, or answers why not.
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

/// The refusal as JSON with its code.
pub fn answer(refused: Refused) -> Response {
  reply.problem(refused.code, refused.status)
}

/// A wrong token is refused, even when a good cookie comes with it.
pub fn shown(
  request: HttpRequest(body),
  context: Context,
  target: String,
) -> Result(Shown, Refused) {
  case request.get_header(request, "authorization") {
    Ok(_) ->
      case reply.has_token(request, context.access_token) {
        True -> Ok(Token)
        False -> Error(unauthorized(context, target))
      }
    Error(Nil) ->
      case cookies.session(request, context) {
        Some(secret) -> Ok(Cookie(secret))
        None -> Error(unauthorized(context, target))
      }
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

/// Nobody knows now whether the caller may go on.
pub type NotChecked {
  /// The store of the sessions gave no answer.
  SessionNotChecked(detail: String)
}

/// May an answer that stays open go on. An error says nothing about it: ask
/// again, and send nothing until then.
pub fn still_admitted(
  context: Context,
  caller: Caller,
) -> Result(Bool, NotChecked) {
  case caller {
    TokenHolder -> Ok(True)
    Browser(cookie:, ..) ->
      case people.session_holds(context.people, context.company, cookie:) {
        Ok(holds) -> Ok(holds)
        Error(refusal) ->
          case refusal {
            people.TryAgain(detail:) -> Error(SessionNotChecked(detail))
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
