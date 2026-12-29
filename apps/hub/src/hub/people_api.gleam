//// Who may enter the company, in the public API: an administrator lists the
//// people, lets them in and shuts them out. `packages/rights` alone says who is
//// an administrator.

import api_keys
import audit
import browser
import gleam/dict
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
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
    use administrators <- result.try(administrators(context, person))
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
    listed_fields(listed, list.contains(administrators, listed.person.id))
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

/// The last change of each person decides.
fn administrators(
  context: Context,
  person: Person,
) -> Result(List(String), Stop) {
  use changes <- result.map(
    rights.list_roles(
      rights.postgres(context.database),
      scope: company,
      person: person.id,
    )
    |> result.map_error(Rights),
  )
  // They come by member and number.
  list.map(changes, fn(change) { #(change.member, change.role) })
  |> dict.from_list
  |> dict.filter(fn(_, role) { role == Some(rights.Lead) })
  |> dict.keys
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
  use listed <- result.try(
    people.everybody(everybody) |> result.map_error(People),
  )
  use found <- result.try(
    list.find(listed, fn(listed) { listed.person.id == member })
    |> result.replace_error(People(people.UnknownPerson)),
  )
  use administrator <- result.map(
    person_answers.is_administrator(store, member) |> result.map_error(Rights),
  )
  listed_fields(found, administrator)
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
  administrator: Bool,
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
    #("administrator", json.bool(administrator)),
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
    People(people.UnknownPerson) -> reply.problem("unknown_person", 404)
    People(people.LocalUser) -> reply.problem("local_user", 409)
    Rights(rights.TryAgain)
    | People(people.TryAgain(_))
    | Database(storage.Unavailable) -> reply.problem("try_again", 503)
    Rights(rights.Invalid(_))
    | Rights(rights.NotFound)
    | Rights(rights.TeamExists)
    | Rights(rights.RoleChanged)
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
