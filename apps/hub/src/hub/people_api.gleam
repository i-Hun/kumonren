//// Who may enter the company, in the public API: an administrator lists the
//// people, lets them in, shuts them out and names the auditors, who see the list
//// too. `packages/rights` alone says who has which role.

import api_keys
import audit
import browser
import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/context.{type Context}
import hub/key_revocation
import hub/person_answers
import hub/record
import hub/reply
import mcp_hub
import people.{type Person}
import rights
import storage
import wisp.{type Request, type Response}

const company = "company"

type Decision {
  Admit
  ShutOut
}

/// Why there is no answer, or why nothing was changed.
type Stop {
  Rights(rights.Refusal)
  People(people.Refusal)
  Database(storage.Failure)
  /// Unknown, waiting, disabled or has to sign in first.
  NotActive
  /// An administrator reads everything already.
  IsAdministrator
}

/// Everybody who signed in or asked to: who waits comes first, then by name. The
/// answer is given only when the entry is written.
pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let shown = {
    use roles <- result.try(roles(rights.postgres(context.database), person.id))
    use Nil <- result.try(
      context.record(entry(person, "people.read", "people", audit.Allowed))
      |> result.map_error(Database),
    )
    use everybody <- result.map(
      people.everybody(context.people) |> result.map_error(People),
    )
    let #(waiting, others) =
      list.filter(everybody, enters_here(context, _))
      |> list.partition(fn(listed) { listed.status == people.Waiting })
    use listed <- list.map(list.append(waiting, others))
    listed_fields(listed, role_of(roles, listed.person.id))
    |> json.object
  }
  case shown {
    Ok(people) -> reply.ok([#("people", json.preprocessed_array(people))], 200)
    Error(stop) -> refuse(stop, context, person, "people.read", "people")
  }
}

/// Where a company signs in nobody can be the local user.
fn enters_here(context: Context, listed: people.Listed) -> Bool {
  option.is_none(context.company) || listed.person.id != people.local_user.id
}

/// The last change of each person in the company, for whoever `by` may see it.
fn roles(
  store: rights.Store,
  by: String,
) -> Result(Dict(String, rights.RoleChange), Stop) {
  // They come by member and number.
  rights.list_roles(store, scope: company, person: by)
  |> result.map(list.map(_, fn(change) { #(change.member, change) }))
  |> result.map(dict.from_list)
  |> result.map_error(Rights)
}

fn role_of(
  roles: Dict(String, rights.RoleChange),
  id: String,
) -> Option(rights.Role) {
  dict.get(roles, id)
  |> option.from_result
  |> option.then(fn(change) { change.role })
}

/// `{"auditor": true}` lets the person read how the company is managed, `false`
/// takes that away. Their other rights stay. A repeat changes nothing.
pub fn put_auditor(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use body <- wisp.require_json(request)
  case values, decode.run(body, decode.at(["auditor"], decode.bool)) {
    [member], Ok(auditor) ->
      case name_auditor(context, person, member, auditor) {
        Ok(fields) -> reply.ok(fields, 200)
        Error(stop) -> refuse(stop, context, person, "role.changed", company)
      }
    [_], Error(_) -> reply.problem("invalid_body", 422)
    _, _ -> wisp.not_found()
  }
}

/// One transaction. The person is checked last: the change holds the lock that
/// `disable` needs to take roles away.
fn name_auditor(
  context: Context,
  person: Person,
  member: String,
  auditor: Bool,
) -> Result(List(#(String, Json)), Stop) {
  use transaction <- storage.transaction(context.database, on_failure: Database)
  let store = rights.in_transaction(transaction)
  let everybody = people.in_transaction(transaction)
  use Nil <- result.try(
    rights.require_administrator(store, person: person.id)
    |> result.map_error(Rights),
  )
  // The holder of the token of the installation gets no role from here.
  use <- bool.guard(
    member == people.local_user.id,
    Error(People(people.LocalUser)),
  )
  use listed <- result.try(find(everybody, member))
  use roles <- result.try(roles(store, person.id))
  let role = role_of(roles, member)
  use <- bool.guard(role == Some(rights.Lead), Error(IsAdministrator))
  let wanted = case auditor {
    True -> Some(rights.Auditor)
    False -> None
  }
  use <- bool.guard(role == wanted, Ok(listed_fields(listed, wanted)))
  let seen =
    dict.get(roles, member)
    |> result.map(fn(change) { change.number })
    |> result.unwrap(0)
  use _ <- result.try(
    rights.change_role(
      store,
      scope: company,
      member:,
      role: wanted,
      seen:,
      person: person.id,
    )
    |> result.map_error(Rights),
  )
  // The role may be taken away from anybody.
  use active <- result.try(
    case auditor {
      True -> people.is_active(everybody, person_id: member)
      False -> Ok(True)
    }
    |> result.map_error(People),
  )
  case active {
    True -> Ok(listed_fields(listed, wanted))
    False -> Error(NotActive)
  }
}

fn find(
  everybody: people.Store,
  member: String,
) -> Result(people.Listed, Stop) {
  use listed <- result.try(
    people.everybody(everybody) |> result.map_error(People),
  )
  list.find(listed, fn(listed) { listed.person.id == member })
  |> result.replace_error(People(people.UnknownPerson))
}

/// `{"admitted": true}` lets the person in and gives no role back; `false` shuts
/// them out, takes every role away and ends their keys. A repeat changes nothing.
pub fn decide(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use body <- wisp.require_json(request)
  case values, decode.run(body, decode.at(["admitted"], decode.bool)) {
    [member], Ok(admitted) -> {
      let decision = case admitted {
        True -> Admit
        False -> ShutOut
      }
      case decided(context, person, member, decision) {
        Ok(fields) -> reply.ok(fields, 200)
        Error(stop) -> {
          let action = case decision {
            Admit -> "person.enabled"
            ShutOut -> "person.disabled"
          }
          // The id in the path is the text of the caller and is not kept.
          refuse(stop, context, person, action, "person")
        }
      }
    }
    [_], Error(_) -> reply.problem("invalid_body", 422)
    _, _ -> wisp.not_found()
  }
}

fn decided(
  context: Context,
  person: Person,
  member: String,
  decision: Decision,
) -> Result(List(#(String, Json)), Stop) {
  use fields <- result.try(change(context, person, member, decision))
  case decision {
    Admit -> Ok(fields)
    // Once more: whoever came back from a provider before the commit still
    // counted as active and kept a key.
    ShutOut ->
      mcp_hub.person_keys.forget(context.database, member)
      |> result.try(fn(_) { browser.forget(context.database, member) })
      |> result.replace(fields)
      |> result.map_error(Database)
  }
}

/// One transaction, with the locks in the order of the command `disable`: the
/// person first, then the rights.
fn change(
  context: Context,
  person: Person,
  member: String,
  decision: Decision,
) -> Result(List(#(String, Json)), Stop) {
  use transaction <- storage.transaction(context.database, on_failure: Database)
  let store = rights.in_transaction(transaction)
  let everybody = people.in_transaction(transaction)
  let by = audit.Person(person.id)
  use Nil <- result.try(
    rights.require_administrator(store, person: person.id)
    |> result.map_error(Rights),
  )
  use Nil <- result.try(case decision {
    // Asked again: the change may have waited for somebody who took the role of
    // this administrator away. `shut_out` asks under its lock.
    Admit -> {
      use Nil <- result.try(
        people.enable(everybody, person_id: member, by:)
        |> result.map_error(People),
      )
      rights.require_administrator(store, person: person.id)
      |> result.map_error(Rights)
    }
    ShutOut -> {
      use Nil <- result.try(
        people.disable(everybody, person_id: member, by:)
        |> result.map_error(People),
      )
      use Nil <- result.try(
        mcp_hub.person_keys.forget(transaction, member)
        |> result.map_error(Database),
      )
      use Nil <- result.try(
        browser.forget(transaction, member) |> result.map_error(Database),
      )
      use Nil <- result.try(
        key_revocation.revoke_of(transaction, member, by:)
        |> result.map_error(unrevoked),
      )
      rights.shut_out(store, member:, by: person.id)
      |> result.map_error(Rights)
    }
  })
  use found <- result.try(find(everybody, member))
  use review <- result.try(
    rights.review(store, person: member) |> result.map_error(Rights),
  )
  use administrator <- result.map(
    person_answers.is_administrator(store, member) |> result.map_error(Rights),
  )
  listed_fields(found, case administrator, review.company {
    True, _ -> Some(rights.Lead)
    False, True -> Some(rights.Auditor)
    False, False -> None
  })
}

fn unrevoked(failed: key_revocation.Unrevoked) -> Stop {
  Database(case failed {
    key_revocation.Keys(api_keys.TryAgain) -> storage.Unavailable
    key_revocation.Keys(api_keys.Failed(detail:)) -> storage.Defect(detail:)
    key_revocation.NotStored(failure) -> failure
  })
}

fn listed_fields(
  listed: people.Listed,
  role: Option(rights.Role),
) -> List(#(String, Json)) {
  let people.Listed(person:, status:, created_at:) = listed
  let access = case status {
    people.Waiting -> "waiting"
    people.Active | people.MustSignIn -> "admitted"
    people.Disabled -> "shut_out"
  }
  [
    #("id", json.string(person.id)),
    #("name", json.string(person.name)),
    #("subject", json.string(person.subject)),
    #("access", json.string(access)),
    #("administrator", json.bool(role == Some(rights.Lead))),
    #("auditor", json.bool(role == Some(rights.Auditor))),
    #(
      "first_seen_at",
      json.string(timestamp.to_rfc3339(created_at, calendar.utc_offset)),
    ),
  ]
}

fn entry(
  person: Person,
  action: String,
  target: String,
  outcome: audit.Outcome,
) -> audit.Action {
  record.action(audit.Person(person.id), None, action, target, outcome)
}

/// Whatever was changed is rolled back already, so the denial is recorded here.
fn refuse(
  stop: Stop,
  context: Context,
  person: Person,
  action: String,
  target: String,
) -> Response {
  case stop {
    Rights(rights.Denied) -> {
      record.keep(context, entry(person, action, target, audit.Denied))
      reply.problem("forbidden", 403)
    }
    Rights(rights.LastAdministrator) -> {
      record.keep(context, entry(person, action, target, audit.Denied))
      reply.problem("last_administrator", 409)
    }
    NotActive -> reply.problem("person_not_active", 422)
    IsAdministrator -> reply.problem("is_administrator", 409)
    Rights(rights.RoleChanged) -> reply.problem("role_changed", 409)
    People(people.UnknownPerson) -> reply.problem("unknown_person", 404)
    People(people.LocalUser) -> reply.problem("local_user", 409)
    Rights(rights.TryAgain)
    | People(people.TryAgain(_))
    | Database(storage.Unavailable) -> reply.problem("try_again", 503)
    Rights(rights.Invalid(_))
    | Rights(rights.NotFound)
    | Rights(rights.TeamExists)
    | Rights(rights.AdministratorExists)
    | Rights(rights.Failed(_))
    | People(people.NotSignedIn)
    | People(people.AttemptRefused)
    | People(people.ProviderRefused(_))
    | People(people.PersonDisabled)
    | People(people.AwaitingApproval)
    | People(people.Failed(_))
    | Database(storage.Constraint(_))
    | Database(storage.Defect(_)) ->
      reply.defect("people: " <> string.inspect(stop))
  }
}
