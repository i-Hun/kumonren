//// The two roles of the company that an administrator gives to a person beside
//// their own rights: operator and auditor.

import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/option.{None, Some}
import gleam/result
import hub/context.{type Context}
import hub/people_shown.{
  type Stop, Database, IsAdministrator, NotActive, People, Rights,
}
import hub/reply
import people.{type Person}
import rights
import storage
import wisp.{type Request, type Response}

/// `{"auditor": true}` lets the person read how the company is managed, `false`
/// takes that away. Their other rights stay. A repeat changes nothing.
pub fn put_auditor(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  put_company_role(
    request,
    context,
    person,
    values,
    rights.Auditor,
    under: "auditor",
  )
}

/// `{"operator": true}` lets the person run the technical side of the
/// installation, `false` takes that away. One person has one of the two roles.
pub fn put_operator(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  put_company_role(
    request,
    context,
    person,
    values,
    rights.Operator,
    under: "operator",
  )
}

fn put_company_role(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
  named: rights.Role,
  under field: String,
) -> Response {
  use body <- wisp.require_json(request)
  case values, decode.run(body, decode.at([field], decode.bool)) {
    [member], Ok(wanted) ->
      case name_role(context, person, member, named, wanted) {
        Ok(fields) -> reply.ok(fields, 200)
        Error(stop) ->
          people_shown.refuse(
            stop,
            context,
            person,
            "role.changed",
            people_shown.company,
          )
      }
    [_], Error(_) -> reply.problem("invalid_body", 422)
    _, _ -> wisp.not_found()
  }
}

/// One transaction. The person is checked last: the change holds the lock that
/// `disable` needs to take roles away. Taking away a role that the person does
/// not have leaves the one that they have.
fn name_role(
  context: Context,
  person: Person,
  member: String,
  named: rights.Role,
  give: Bool,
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
  use listed <- result.try(people_shown.find(everybody, member))
  use roles <- result.try(people_shown.roles(store, person.id))
  let role = people_shown.role_of(roles, member)
  use <- bool.guard(role == Some(rights.Lead), Error(IsAdministrator))
  let wanted = case give {
    True -> Some(named)
    False if role == Some(named) -> None
    False -> role
  }
  use <- bool.guard(
    role == wanted,
    Ok(people_shown.listed_fields(listed, wanted)),
  )
  let seen =
    dict.get(roles, member)
    |> result.map(fn(change) { change.number })
    |> result.unwrap(0)
  use _ <- result.try(
    rights.change_role(
      store,
      scope: people_shown.company,
      member:,
      role: wanted,
      seen:,
      person: person.id,
    )
    |> result.map_error(Rights),
  )
  // The role may be taken away from anybody.
  use active <- result.try(
    case give {
      True -> people.is_active(everybody, person_id: member)
      False -> Ok(True)
    }
    |> result.map_error(People),
  )
  case active {
    True -> Ok(people_shown.listed_fields(listed, wanted))
    False -> Error(NotActive)
  }
}
