//// Making, listing and ending API keys. A person has their own, an
//// administrator makes those of teams and sees and ends every key. A request
//// with a key reaches none of this (`hub/key_scope`).

import api_keys.{type Key}
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/context.{type Context}
import hub/reply
import people.{type Person}
import rights
import storage
import wisp.{type Request, type Response}

type New {
  New(name: String, access: api_keys.Access, days: Int)
}

pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use administrator <- with_administrator(context, person)
  let owner = case administrator {
    True -> None
    False -> Some(api_keys.Person(person.id))
  }
  case api_keys.keys(context.keys, owner) {
    Ok(keys) -> reply.ok([#("keys", json.array(keys, key_json))], 200)
    Error(refusal) -> refused(refusal)
  }
}

pub fn create(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use <- with_grant(context, person)
  use new <- wanted(request)
  let made = make(context.keys, api_keys.Person(person.id), new, person.id)
  case made {
    Ok(created) -> shown_once(created)
    Error(refusal) -> refused(refusal)
  }
}

/// A key works without a browser. For a person of a company the hub can then
/// ask the provider only with their grant (`/background`, ADR-0022), so without
/// one the key would stop within minutes.
fn with_grant(
  context: Context,
  person: Person,
  next: fn() -> Response,
) -> Response {
  let of_company = context.company != None && person.id != people.local_user.id
  use <- bool.lazy_guard(!of_company, next)
  case people.background(context.people, context.company).grant(person.id) {
    Ok(people.Given) -> next()
    Ok(people.Absent) | Ok(people.Withdrawn) ->
      reply.problem("background_grant_needed", 409)
    Error(people.TryAgain(_)) -> reply.problem("try_again", 503)
    Error(people.NotSignedIn as refusal)
    | Error(people.AttemptRefused as refusal)
    | Error(people.ProviderRefused(_) as refusal)
    | Error(people.PersonDisabled as refusal)
    | Error(people.UnknownPerson as refusal)
    | Error(people.LocalUser as refusal)
    | Error(people.Failed(_) as refusal) ->
      reply.defect("keys: " <> string.inspect(refusal))
  }
}

/// The key and the membership of its principal are one change.
pub fn create_of_team(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [team] -> {
      use administrator <- with_administrator(context, person)
      use <- bool.guard(!administrator, reply.problem("forbidden", 403))
      use new <- wanted(request)
      let made = {
        use tx <- storage.transaction(context.db, on_failure: broken)
        use created <- result.try(
          make(api_keys.in_transaction(tx), api_keys.Team(team), new, person.id)
          |> result.map_error(refused),
        )
        rights.change_role(
          rights.in_transaction(tx),
          scope: "team/" <> team,
          member: api_keys.principal(created.key),
          role: Some(rights.Member),
          seen: 0,
          person: person.id,
        )
        |> result.replace(created)
        |> result.map_error(no_role)
      }
      case made {
        Ok(created) -> shown_once(created)
        Error(response) -> response
      }
    }
    _ -> wisp.not_found()
  }
}

/// An owner ends their own key, an administrator any key.
pub fn revoke(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  case values {
    [id] -> {
      use administrator <- with_administrator(context, person)
      case may_end(context, person, id, administrator) {
        Ok(True) -> end(context, person, id)
        Ok(False) -> reply.problem("unknown_key", 404)
        Error(refusal) -> refused(refusal)
      }
    }
    _ -> wisp.not_found()
  }
}

fn may_end(
  context: Context,
  person: Person,
  id: String,
  administrator: Bool,
) -> Result(Bool, api_keys.Refusal) {
  use <- bool.guard(administrator, Ok(True))
  api_keys.keys(context.keys, Some(api_keys.Person(person.id)))
  |> result.map(list.any(_, fn(key) { key.id == id }))
}

/// A dead key of a team leaves the team too.
fn end(context: Context, person: Person, id: String) -> Response {
  let ended = {
    use tx <- storage.transaction(context.db, on_failure: broken)
    use key <- result.try(
      api_keys.revoke(api_keys.in_transaction(tx), id:, by: person.id)
      |> result.map_error(refused),
    )
    case key.owner {
      api_keys.Person(..) -> Ok(key)
      api_keys.Team(team) ->
        leave(rights.in_transaction(tx), team, api_keys.principal(key), person)
        |> result.replace(key)
        |> result.map_error(no_role)
    }
  }
  case ended {
    Ok(key) -> reply.ok(fields(key), 200)
    Error(response) -> response
  }
}

fn leave(
  store: rights.Store,
  team: String,
  member: String,
  person: Person,
) -> Result(Nil, rights.Refusal) {
  let scope = "team/" <> team
  use changes <- result.try(rights.list_roles(store, scope:, person: person.id))
  let of_member = list.filter(changes, fn(change) { change.member == member })
  let last =
    list.fold(of_member, #(0, None), fn(last, change) {
      case change.number > last.0 {
        True -> #(change.number, change.role)
        False -> last
      }
    })
  case last {
    #(_, None) -> Ok(Nil)
    #(seen, Some(_)) ->
      rights.change_role(
        store,
        scope:,
        member:,
        role: None,
        seen:,
        person: person.id,
      )
      |> result.replace(Nil)
  }
}

fn with_administrator(
  context: Context,
  person: Person,
  next: fn(Bool) -> Response,
) -> Response {
  case rights.management(rights.postgres(context.db), person: person.id) {
    Ok(management) -> next(management.creates_teams)
    Error(refusal) -> no_role(refusal)
  }
}

fn make(
  store: api_keys.Store,
  owner: api_keys.Owner,
  new: New,
  by: String,
) -> Result(api_keys.Created, api_keys.Refusal) {
  let New(name:, access:, days:) = new
  api_keys.create(store, owner:, name:, access:, days:, by:)
}

fn wanted(request: Request, next: fn(New) -> Response) -> Response {
  use body <- wisp.require_json(request)
  let decoder = {
    use name <- decode.field("name", decode.string)
    use access <- decode.field("access", decode.string)
    use days <- decode.field("days", decode.int)
    decode.success(#(name, access, days))
  }
  case decode.run(body, decoder) {
    Ok(#(name, "read", days)) -> next(New(name:, access: api_keys.Read, days:))
    Ok(#(name, "write", days)) ->
      next(New(name:, access: api_keys.Write, days:))
    Ok(_) | Error(_) -> reply.problem("invalid_body", 422)
  }
}

/// The only answer that ever holds the secret.
fn shown_once(created: api_keys.Created) -> Response {
  reply.ok(
    [#("secret", json.string(created.secret)), ..fields(created.key)],
    201,
  )
}

fn key_json(key: Key) -> json.Json {
  json.object(fields(key))
}

fn fields(key: Key) -> List(#(String, json.Json)) {
  let owner = case key.owner {
    api_keys.Person(id) -> "person/" <> id
    api_keys.Team(name) -> "team/" <> name
  }
  let access = case key.access {
    api_keys.Read -> "read"
    api_keys.Write -> "write"
  }
  [
    #("id", json.string(key.id)),
    #("owner", json.string(owner)),
    #("name", json.string(key.name)),
    #("access", json.string(access)),
    #("created_at", time(key.created_at)),
    #("expires_at", time(key.expires_at)),
    #("working", json.bool(key.live)),
  ]
}

fn time(seconds: Int) -> json.Json {
  timestamp.from_unix_seconds(seconds)
  |> timestamp.to_rfc3339(calendar.utc_offset)
  |> json.string
}

fn refused(refusal: api_keys.Refusal) -> Response {
  case refusal {
    api_keys.Invalid("days") -> reply.problem("invalid_days", 422)
    api_keys.Invalid(_) -> reply.problem("invalid_name", 422)
    api_keys.NotFound -> reply.problem("unknown_key", 404)
    api_keys.TryAgain -> reply.problem("try_again", 503)
    api_keys.TooMany(_) -> reply.defect("keys: " <> string.inspect(refusal))
    api_keys.Failed(detail:) -> reply.defect("keys: " <> detail)
  }
}

fn no_role(refusal: rights.Refusal) -> Response {
  case refusal {
    rights.NotFound | rights.Invalid(_) -> reply.problem("unknown_team", 404)
    rights.TryAgain | rights.RoleChanged -> reply.problem("try_again", 503)
    rights.Denied
    | rights.TeamExists
    | rights.LastAdministrator
    | rights.AdministratorExists
    | rights.Failed(_) -> reply.defect("keys: " <> string.inspect(refusal))
  }
}

fn broken(failure: storage.Failure) -> Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(name) -> reply.defect("keys: constraint " <> name)
    storage.Defect(detail) -> reply.defect("keys: " <> detail)
  }
}
