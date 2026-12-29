//// What the routes about keys share: the limit of a key, its entry in the action
//// log and the answers.

import api_keys
import audit
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/api_caller
import hub/context.{type Context}
import hub/record
import hub/reply
import people.{type Person}
import pog
import storage
import usage
import wisp.{type Request, type Response}

/// A million dollars. Anything above it is a slip.
const highest_limit = 1_000_000_000_000

pub fn set_limit(
  transaction: pog.Connection,
  context: Context,
  person: Person,
  id: String,
  name: String,
  limit: Int,
) -> Result(Nil, Response) {
  use Nil <- result.try(
    usage.set_limit(
      usage.limits_in(usage.postgres(context.database), transaction),
      account: api_keys.account(id),
      period: context.period,
      limit_micro: Some(limit),
    )
    |> result.map_error(fn(refusal) {
      case refusal == usage.TryAgain {
        True -> reply.problem("try_again", 503)
        False -> reply.defect("limit of a key: " <> string.inspect(refusal))
      }
    }),
  )
  let facts = dict.from_list([#("limit_micro", audit.Number(limit))])
  audit.record_action(
    transaction,
    audit.Action(..action(person, id, name), facts:),
  )
  |> result.map_error(not_stored)
}

pub fn action(person: Person, id: String, name: String) -> audit.Action {
  record.action(
    audit.Person(person.id),
    None,
    name,
    "key/" <> id,
    audit.Allowed,
  )
}

pub fn time(seconds: Int) -> Json {
  timestamp.from_unix_seconds(seconds)
  |> timestamp.to_rfc3339(calendar.utc_offset)
  |> json.string
}

pub fn body(
  request: Request,
  decoder: Decoder(value),
  next: fn(value) -> Response,
) -> Response {
  use body <- wisp.require_json(request)
  case decode.run(body, decoder) {
    Ok(value) -> next(value)
    Error(_) -> reply.problem("invalid_body", 422)
  }
}

pub fn valid(holds: Bool, code: String, next: fn() -> Response) -> Response {
  case holds {
    True -> next()
    False -> reply.problem(code, 422)
  }
}

pub fn is_limit(limit_micro: Int) -> Bool {
  int.clamp(limit_micro, 1, highest_limit) == limit_micro
}

pub fn either(answer: Result(Response, Response)) -> Response {
  case answer {
    Ok(response) | Error(response) -> response
  }
}

pub fn trouble(problem: api_keys.Trouble) -> Response {
  api_caller.answer(api_caller.key_trouble(problem))
}

pub fn not_stored(failure: storage.Failure) -> Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(_) | storage.Defect(_) ->
      reply.defect("keys: " <> string.inspect(failure))
  }
}
