//// The keys of a person in the public API (ADR-0065). Only the person sees and
//// changes them. The secret is in one answer, the one that made the key.

import api_keys.{type Listed}
import audit
import gleam/bool
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/api_caller
import hub/context.{type Context}
import hub/person_answers
import hub/record
import hub/reply
import hub/turn_access
import hub/written_agent
import people.{type Person}
import pog
import rights
import storage
import usage
import webhooks
import wisp.{type Request, type Response}

const day_seconds = 86_400

const longest_days = 366

/// A million dollars. Anything above it is a slip.
const highest_limit = 1_000_000_000_000

type Wanted {
  Wanted(
    name: String,
    team: Option(String),
    agent: Option(String),
    days: Int,
    limit_micro: Int,
  )
}

pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let answer = {
    use away <- result.try(works_while_away(context, person))
    use keys <- result.try(of_person(context.db, person))
    let accounts =
      list.map(keys, fn(listed) { api_keys.account(listed.key.id) })
    use used <- result.map(
      usage.used(context.db, accounts, context.period)
      |> result.map_error(not_stored),
    )
    let keys = json.array(keys, view(_, used))
    reply.ok([#("works_while_away", json.bool(away)), #("keys", keys)], 200)
  }
  either(answer)
}

/// Without this permission a program can ask only while its owner is signed in
/// or was a moment ago.
fn works_while_away(
  context: Context,
  person: Person,
) -> Result(Bool, Response) {
  let alone = context.company == None || person.id == people.local_user.id
  use <- bool.guard(alone, Ok(True))
  people.background(context.people, context.company).grant(person.id)
  |> result.map(fn(grant) { grant == people.Given })
  |> result.map_error(fn(refusal) {
    api_caller.answer(api_caller.refused(refusal, context, "api"))
  })
}

/// A repeat with the same idempotency key gives the same key a new secret, as
/// long as no program has used the one before.
pub fn create(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use request_key <- turn_access.require_key(request)
  use wanted <- body(request, wanted_decoder())
  use <- valid(wanted.days >= 1 && wanted.days <= longest_days, "invalid_days")
  use <- valid(is_limit(wanted.limit_micro), "invalid_limit")
  use <- may_use(context, person, wanted)
  let created = {
    use tx <- storage.transaction(context.db, on_failure: not_stored)
    use created <- result.try(
      api_keys.create(
        tx,
        person_id: person.id,
        request_key:,
        name: wanted.name,
        team: wanted.team,
        agent: wanted.agent,
        seconds: wanted.days * day_seconds,
      )
      |> result.map_error(not_created),
    )
    set_limit(
      tx,
      context,
      person,
      created.id,
      "key.created",
      wanted.limit_micro,
    )
    |> result.replace(created)
  }
  created
  |> result.map(fn(created) {
    [
      #("id", json.string(created.id)),
      #("secret", json.string(created.secret)),
      #("expires_at", time(created.expires_at)),
    ]
    |> reply.ok(200)
  })
  |> either
}

/// Changes the limit of a key. What it has spent already still counts.
pub fn change(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use id <- only(values)
  use limit <- body(request, decode.at(["limit_micro"], decode.int))
  use <- valid(is_limit(limit), "invalid_limit")
  let changed = {
    use tx <- storage.transaction(context.db, on_failure: not_stored)
    use Nil <- result.try(owns(tx, person, id))
    set_limit(tx, context, person, id, "key.limit", limit)
    |> result.replace(wisp.no_content())
  }
  either(changed)
}

/// A repeat changes nothing.
pub fn revoke(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use id <- only(values)
  let revoked = {
    use tx <- storage.transaction(context.db, on_failure: not_stored)
    use revoked <- result.try(
      api_keys.revoke(tx, person_id: person.id, key_id: id)
      |> result.map_error(trouble),
    )
    case revoked {
      None -> Error(unknown_key())
      Some(api_keys.RevokedBefore) -> Ok(wisp.no_content())
      Some(api_keys.RevokedNow) -> {
        use Nil <- result.try(
          webhooks.turn_off(tx, key_id: id) |> result.map_error(not_stored),
        )
        action(person, id, "key.revoked")
        |> audit.record_action(tx, _)
        |> result.replace(wisp.no_content())
        |> result.map_error(not_stored)
      }
    }
  }
  either(revoked)
}

/// A team and an agent that the person may use now. The key gives neither: both
/// are checked again when a program asks.
fn may_use(
  context: Context,
  person: Person,
  wanted: Wanted,
  next: fn() -> Response,
) -> Response {
  let scope = option.map(wanted.team, fn(team) { "team/" <> team })
  let allowed = {
    use Nil <- result.try(case scope {
      None -> Ok(Nil)
      Some(scope) ->
        context.conversations.may_use(person.id, scope)
        |> result.map_error(no_team)
    })
    case wanted.agent {
      None -> Ok(Nil)
      Some(agent) ->
        written_agent.may_choose(context, person.id, scope, agent)
        |> result.map_error(fn(stop) {
          case stop {
            written_agent.NotThere -> reply.problem("unknown_agent", 404)
            written_agent.Unknown -> reply.problem("try_again", 503)
          }
        })
    }
  }
  case allowed {
    Ok(Nil) -> next()
    Error(refused) -> refused
  }
}

/// Whether a team exists is not told either.
fn no_team(refusal: rights.Refusal) -> Response {
  case refusal {
    rights.NotFound | rights.Denied | rights.Invalid(_) ->
      reply.problem("unknown_team", 404)
    rights.TeamExists
    | rights.RoleChanged
    | rights.LastAdministrator
    | rights.AdministratorExists
    | rights.TryAgain
    | rights.Failed(_) -> person_answers.refused(refusal)
  }
}

fn set_limit(
  tx: pog.Connection,
  context: Context,
  person: Person,
  id: String,
  name: String,
  limit: Int,
) -> Result(Nil, Response) {
  use Nil <- result.try(
    usage.set_limit(
      usage.limits_in(usage.postgres(context.db), tx),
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
  audit.record_action(tx, audit.Action(..action(person, id, name), facts:))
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

/// An error for a key that the person does not have or has revoked.
pub fn owns(
  db: pog.Connection,
  person: Person,
  id: String,
) -> Result(Nil, Response) {
  use keys <- result.try(of_person(db, person))
  case list.any(keys, fn(listed) { listed.key.id == id }) {
    True -> Ok(Nil)
    False -> Error(unknown_key())
  }
}

fn of_person(
  db: pog.Connection,
  person: Person,
) -> Result(List(Listed), Response) {
  api_keys.of_person(db, person_id: person.id) |> result.map_error(trouble)
}

fn view(listed: Listed, used: List(#(String, Int, Int))) -> Json {
  let account = api_keys.account(listed.key.id)
  let money =
    list.find(used, fn(row) { row.0 == account })
    |> option.from_result
  let state = case listed.state {
    api_keys.Works -> "works"
    api_keys.Expired -> "expired"
    // Such a key is not in the list.
    api_keys.Revoked -> "revoked"
  }
  json.object([
    #("id", json.string(listed.key.id)),
    #("name", json.string(listed.key.name)),
    #("team", json.nullable(listed.key.team, json.string)),
    #("agent", json.nullable(listed.key.agent, json.string)),
    #("created_at", time(listed.created_at)),
    #("expires_at", time(listed.expires_at)),
    #("used_at", json.nullable(listed.used_at, time)),
    #("state", json.string(state)),
    #("limit_micro", json.nullable(money, fn(row) { json.int(row.1) })),
    #("used_micro", json.nullable(money, fn(row) { json.int(row.2) })),
  ])
}

fn time(seconds: Int) -> Json {
  timestamp.from_unix_seconds(seconds)
  |> timestamp.to_rfc3339(calendar.utc_offset)
  |> json.string
}

fn wanted_decoder() -> Decoder(Wanted) {
  let text = decode.optional(decode.string)
  use name <- decode.field("name", decode.string)
  use team <- decode.optional_field("team", None, text)
  use agent <- decode.optional_field("agent", None, text)
  use days <- decode.field("days", decode.int)
  use limit_micro <- decode.field("limit_micro", decode.int)
  decode.success(Wanted(name:, team:, agent:, days:, limit_micro:))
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

fn valid(holds: Bool, code: String, next: fn() -> Response) -> Response {
  case holds {
    True -> next()
    False -> reply.problem(code, 422)
  }
}

fn is_limit(limit_micro: Int) -> Bool {
  int.clamp(limit_micro, 1, highest_limit) == limit_micro
}

pub fn only(values: List(String), next: fn(String) -> Response) -> Response {
  case values {
    [id] -> next(id)
    _ -> wisp.not_found()
  }
}

fn not_created(reason: api_keys.NotCreated) -> Response {
  case reason {
    api_keys.InvalidName -> reply.problem("invalid_name", 422)
    api_keys.InvalidPeriod -> reply.problem("invalid_days", 422)
    api_keys.TooMany -> reply.problem("too_many_keys", 409)
    api_keys.RequestKeyReused -> reply.problem("idempotency_key_reused", 409)
    api_keys.CreateTrouble(problem) -> trouble(problem)
  }
}

pub fn either(answer: Result(Response, Response)) -> Response {
  case answer {
    Ok(response) | Error(response) -> response
  }
}

pub fn unknown_key() -> Response {
  reply.problem("unknown_key", 404)
}

fn trouble(problem: api_keys.Trouble) -> Response {
  api_caller.answer(api_caller.key_trouble(problem))
}

pub fn not_stored(failure: storage.Failure) -> Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(_) | storage.Defect(_) ->
      reply.defect("keys: " <> string.inspect(failure))
  }
}
