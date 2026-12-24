//// A request that carries an API key: is the key good, is its owner within
//// their limits, may it send this, and is the owner still here.

import api_keys.{type Key}
import gleam/http.{Get, Head}
import gleam/http/request.{type Request as HttpRequest}
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/key_scope
import hub/record
import people
import wisp

/// Why a request is not served.
pub type Refused {
  Refused(status: Int, code: String)
  /// The owner used up the requests of this minute.
  Limited(retry_after: Int)
}

pub fn admit(
  request: HttpRequest(body),
  context: Context,
  target: String,
  secret: String,
) -> Result(Key, Refused) {
  use key <- result.try(
    api_keys.authenticate(context.keys, secret)
    |> result.map_error(refused(_, context, target)),
  )
  use Nil <- result.try(
    api_keys.count_request(
      context.keys,
      key.owner,
      context.key_limits.per_minute,
    )
    |> result.map_error(refused(_, context, target)),
  )
  use Nil <- result.try(check_body(request, context.key_limits.body_bytes))
  use Nil <- result.try(check_scope(request, context, target, key))
  use Nil <- result.map(check_owner(request, context, target, key))
  key
}

/// Does the key still work and is its owner still here. An error says nothing.
pub fn still_admitted(context: Context, key: Key) -> Result(Bool, Nil) {
  case api_keys.working(context.keys, key.id) {
    Ok(_) ->
      context.is_active(api_keys.principal(key)) |> result.replace_error(Nil)
    Error(api_keys.NotFound) -> Ok(False)
    Error(api_keys.Invalid(_))
    | Error(api_keys.TooMany(_))
    | Error(api_keys.TryAgain)
    | Error(api_keys.Failed(_)) -> Error(Nil)
  }
}

/// The server reads no more than the announced length. Without one the hub
/// would learn the size only by reading the body.
fn check_body(request: HttpRequest(body), limit: Int) -> Result(Nil, Refused) {
  case
    request.get_header(request, "transfer-encoding"),
    request.get_header(request, "content-length")
  {
    Ok(_), _ -> Error(Refused(411, "length_required"))
    Error(Nil), Error(Nil) -> Ok(Nil)
    Error(Nil), Ok(length) ->
      case int.parse(length) {
        Ok(length) if length <= limit -> Ok(Nil)
        _ -> Error(Refused(413, "body_too_large"))
      }
  }
}

fn check_scope(
  request: HttpRequest(body),
  context: Context,
  target: String,
  key: Key,
) -> Result(Nil, Refused) {
  let path = list.drop(request.path_segments(request), 2)
  case key_scope.allows(key, request.method, path) {
    True -> Ok(Nil)
    False -> {
      record.refused(context, "key.scope_refused", target)
      Error(Refused(403, "key_scope"))
    }
  }
}

/// Reading asks what open work asks; anything else may start new work, so it
/// asks for a clear yes (ADR-0022).
fn check_owner(
  request: HttpRequest(body),
  context: Context,
  target: String,
  key: Key,
) -> Result(Nil, Refused) {
  let owner = api_keys.principal(key)
  let inactive = fn() {
    record.refused(context, "key.owner_refused", target)
    Refused(401, "owner_inactive")
  }
  let answer = case request.method {
    Get | Head ->
      context.is_active(owner)
      |> result.map(fn(active) {
        case active {
          True -> Ok(Nil)
          False -> Error(inactive())
        }
      })
    _ ->
      context.may_start(owner)
      |> result.map(fn(start) {
        case start {
          people.MayStart -> Ok(Nil)
          people.AskAgain | people.NoAnswer(_) ->
            Error(Refused(503, "try_again"))
        }
      })
  }
  case answer {
    Ok(answer) -> answer
    Error(people.NotSignedIn) | Error(people.PersonDisabled) ->
      Error(inactive())
    Error(people.TryAgain(detail:)) -> {
      wisp.log_warning("owner of a key without an answer: " <> detail)
      Error(Refused(503, "try_again"))
    }
    Error(people.AttemptRefused as refusal)
    | Error(people.ProviderRefused(_) as refusal)
    | Error(people.UnknownPerson as refusal)
    | Error(people.LocalUser as refusal)
    | Error(people.Failed(_) as refusal) -> {
      wisp.log_error("owner of a key: " <> string.inspect(refusal))
      Error(Refused(500, "internal"))
    }
  }
}

fn refused(
  refusal: api_keys.Refusal,
  context: Context,
  target: String,
) -> Refused {
  case refusal {
    api_keys.NotFound -> {
      record.refused(context, "token.refused", target)
      Refused(401, "unauthorized")
    }
    api_keys.TooMany(retry_after:) -> Limited(retry_after:)
    api_keys.TryAgain -> Refused(503, "try_again")
    api_keys.Invalid(_) | api_keys.Failed(_) -> {
      wisp.log_error("keys: " <> string.inspect(refusal))
      Refused(500, "internal")
    }
  }
}
