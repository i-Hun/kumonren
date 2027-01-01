//// Who sends a request to the public API, for the routes of Wisp and for the
//// event stream of Mist. A request with an `authorization` header is judged by
//// its token alone, any other one by the session cookie of the browser. The
//// token is the one of the local user or the key of a program.

import api_keys.{type Key}
import audit
import gleam/bool
import gleam/crypto
import gleam/http.{Get, Head}
import gleam/http/request.{type Request as HttpRequest}
import gleam/http/response
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/cookies
import hub/emergency
import hub/key_owner
import hub/key_session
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
  /// A program with a key of this person, or of a team: then `person` is the
  /// principal of the key. It is not the person: only a route that says so
  /// serves it, and only for what the key opens.
  Program(person: Person, key: Key)
}

/// Why a request is not served: the status and the code of the answer.
pub type Refused {
  Refused(status: Int, code: String)
}

/// What a request shows. The session of the cookie is not checked yet.
pub type Shown {
  Token
  Cookie(cookie: String, emergency: Bool)
  /// The key is not checked yet.
  Secret(secret: String)
}

/// Whom the request is for. The holder of the token is the local user.
pub fn person(caller: Caller) -> Person {
  case caller {
    TokenHolder -> people.local_user
    Browser(visit:, ..) -> visit.person
    Program(person:, ..) -> person
  }
}

/// A page sends this with what it asks by itself, so that it keeps no session.
fn unattended(request: HttpRequest(body)) -> Bool {
  request.get_header(request, "x-unattended") == Ok("1")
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
    Token ->
      emergency.before_admission(context, people.local_user.id)
      |> result.replace(TokenHolder)
      |> result.map_error(refused(_, context, target))
    Secret(secret:) -> program(context, target, secret)
    Cookie(cookie:, emergency:) -> {
      use visit <- result.try(
        emergency.provider(context, emergency:, cookie:)
        |> result.try(people.resume_session(
          context.people,
          _,
          cookie:,
          unattended: unattended(request),
        ))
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

/// The program with this key, as long as its owner may work. Nobody has to be
/// there for a key of a team.
fn program(
  context: Context,
  target: String,
  secret: String,
) -> Result(Caller, Refused) {
  use key <- result.try(
    api_keys.admit(context.database, secret:)
    |> result.map_error(key_refused(_, context, target)),
  )
  let owner = case key.owner {
    api_keys.Team(_) -> Ok(Some(key_owner.service(key)))
    api_keys.Person(id:) -> {
      use active <- result.try(context.is_active(id))
      use <- bool.guard(!active, Ok(None))
      people.find_person(context.people, person_id: id) |> result.map(Some)
    }
  }
  case owner {
    Ok(Some(person)) ->
      emergency.before_admission(context, person.id)
      |> result.replace(Program(person:, key:))
      |> result.map_error(refused(_, context, target))
    Ok(None) -> Error(key_denied(context, target, "person_not_active"))
    Error(refusal) -> Error(refused(refusal, context, target))
  }
}

fn key_refused(
  reason: api_keys.NotAdmitted,
  context: Context,
  target: String,
) -> Refused {
  case reason {
    api_keys.UnknownKey -> unauthorized(context, target)
    api_keys.KeyExpired -> key_denied(context, target, "key_expired")
    api_keys.KeyRevoked -> key_denied(context, target, "key_revoked")
    // Not recorded: the log would grow as fast as the program asks.
    api_keys.TooFast -> Refused(429, "too_many_requests")
    api_keys.AdmitTrouble(trouble) -> key_trouble(trouble)
  }
}

pub fn key_trouble(trouble: api_keys.Trouble) -> Refused {
  key_session.log(trouble)
  case trouble {
    api_keys.TryAgain -> Refused(503, "try_again")
    api_keys.Failed(_) -> Refused(500, "internal")
  }
}

/// Whoever shows the secret of a key may hear why it opens nothing.
pub fn key_denied(context: Context, target: String, code: String) -> Refused {
  record.refused(context, "key.refused", target)
  Refused(401, code)
}

/// A working key asks for what no key may do.
pub fn not_for_keys(context: Context) -> Refused {
  admitted_key_denied(context, "not_for_keys")
}

/// The program is known to be let in, so every such refusal is recorded.
pub fn admitted_key_denied(context: Context, code: String) -> Refused {
  let entry =
    record.action(audit.Anonymous, None, "key.refused", "api", audit.Denied)
  record.keep(context, entry)
  Refused(401, code)
}

/// `require` for whatever only the person does: a program is turned away.
pub fn require_person(
  request: Request,
  context: Context,
  next: fn(Caller) -> Response,
) -> Response {
  use caller <- require(request, context)
  case caller {
    TokenHolder | Browser(..) -> next(caller)
    Program(..) -> not_for_keys(context) |> answer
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
  let answer = reply.problem(refused.code, refused.status)
  case refused.status {
    // Requests are counted by the minute of the clock.
    429 -> response.set_header(answer, "retry-after", "60")
    _ -> answer
  }
}

/// A wrong token is refused, even when a good cookie comes with it.
pub fn shown(
  request: HttpRequest(body),
  context: Context,
  target: String,
) -> Result(Shown, Refused) {
  case request.get_header(request, "authorization") {
    Ok(_) -> {
      let token = reply.bearer(request) |> option.unwrap("")
      case reply.has_token(request, context.access_token) {
        True -> Ok(Token)
        False ->
          case api_keys.is_secret(token) {
            True -> Ok(Secret(token))
            False -> Error(unauthorized(context, target))
          }
      }
    }
    Error(Nil) ->
      case cookies.session(request, context) {
        Some(session) -> Ok(Cookie(session.secret, session.emergency))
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
  /// The store of the keys gave no answer.
  KeyNotChecked(api_keys.Trouble)
}

/// May an answer that stays open go on. An error says nothing about it: ask
/// again, and send nothing until then.
pub fn still_admitted(
  context: Context,
  caller: Caller,
) -> Result(Bool, NotChecked) {
  case caller {
    TokenHolder -> Ok(True)
    Program(key:, ..) ->
      case api_keys.find(context.database, key_id: key.id) {
        Ok(found) -> {
          use <- bool.guard(found != Some(#(key, api_keys.Works)), Ok(False))
          case key.owner {
            api_keys.Team(_) -> Ok(True)
            // Somebody who waits keeps their keys, which open nothing.
            api_keys.Person(id:) ->
              context.is_active(id)
              |> result.map_error(fn(refusal) {
                SessionNotChecked(string.inspect(refusal))
              })
          }
        }
        Error(trouble) -> {
          key_session.log(trouble)
          Error(KeyNotChecked(trouble))
        }
      }
    Browser(cookie:, visit:) -> {
      let emergency =
        context.company != None && visit.person.id == people.local_user.id
      let holds =
        emergency.provider(context, emergency:, cookie:)
        |> result.try(people.session_holds(context.people, _, cookie:))
      case holds {
        Ok(holds) -> Ok(holds)
        Error(refusal) ->
          case refusal {
            people.TryAgain(detail:) -> Error(SessionNotChecked(detail))
            // The emergency account is off.
            people.NotSignedIn -> Ok(False)
            people.AttemptRefused
            | people.ProviderRefused(_)
            | people.PersonDisabled
            | people.AwaitingApproval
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
    | people.AwaitingApproval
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
