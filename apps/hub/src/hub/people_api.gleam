//// Who may enter the company, in the public API: an administrator lists the
//// people, lets them in and shuts them out. Operators and auditors see the list
//// too. `packages/rights` alone says who has which role.

import api_keys
import audit
import browser
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/context.{type Context}
import hub/key_revocation
import hub/people_shown.{type Stop, Database, People, Rights}
import hub/person_answers
import hub/reply
import mcp_hub
import people.{type Person}
import rights
import storage
import wisp.{type Request, type Response}

type Decision {
  Admit
  ShutOut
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
    use roles <- result.try(people_shown.roles(
      rights.postgres(context.database),
      person.id,
    ))
    use Nil <- result.try(
      context.record(people_shown.entry(
        person,
        "people.read",
        "people",
        audit.Allowed,
      ))
      |> result.map_error(Database),
    )
    use everybody <- result.map(
      people.everybody(context.people) |> result.map_error(People),
    )
    let #(waiting, others) =
      list.filter(everybody, enters_here(context, _))
      |> list.partition(fn(listed) { listed.status == people.Waiting })
    use listed <- list.map(list.append(waiting, others))
    people_shown.listed_fields(
      listed,
      people_shown.role_of(roles, listed.person.id),
    )
    |> json.object
  }
  case shown {
    Ok(people) -> reply.ok([#("people", json.preprocessed_array(people))], 200)
    Error(stop) ->
      people_shown.refuse(stop, context, person, "people.read", "people")
  }
}

/// Where a company signs in nobody can be the local user.
fn enters_here(context: Context, listed: people.Listed) -> Bool {
  option.is_none(context.company) || listed.person.id != people.local_user.id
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
          people_shown.refuse(stop, context, person, action, "person")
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
  use found <- result.try(people_shown.find(everybody, member))
  use review <- result.try(
    rights.review(store, person: member) |> result.map_error(Rights),
  )
  use administrator <- result.map(
    person_answers.is_administrator(store, member) |> result.map_error(Rights),
  )
  people_shown.listed_fields(
    found,
    case administrator, review.operates, review.company {
      True, _, _ -> Some(rights.Lead)
      False, True, _ -> Some(rights.Operator)
      False, False, True -> Some(rights.Auditor)
      False, False, False -> None
    },
  )
}

fn unrevoked(failed: key_revocation.Unrevoked) -> Stop {
  Database(case failed {
    key_revocation.Keys(api_keys.TryAgain) -> storage.Unavailable
    key_revocation.Keys(api_keys.Failed(detail:)) -> storage.Defect(detail:)
    key_revocation.NotStored(failure) -> failure
  })
}
