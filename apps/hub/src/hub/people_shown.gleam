//// What the calls on the people of the company share: why one is refused and
//// how a person is shown.

import audit
import gleam/dict.{type Dict}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/context.{type Context}
import hub/record
import hub/reply
import hub/team_roles
import people.{type Person}
import rights
import storage
import wisp.{type Response}

pub const company = "company"

/// Why there is no answer, or why nothing was changed.
pub type Stop {
  Rights(rights.Refusal)
  People(people.Refusal)
  Database(storage.Failure)
  /// Unknown, waiting, disabled or has to sign in first.
  NotActive
  /// An administrator reads everything already.
  IsAdministrator
}

/// The last change of each person in the company, for whoever `by` may see it.
pub fn roles(
  store: rights.Store,
  by: String,
) -> Result(Dict(String, rights.RoleChange), Stop) {
  // They come by member and number.
  rights.list_roles(store, scope: company, person: by)
  |> result.map(list.map(_, fn(change) { #(change.member, change) }))
  |> result.map(dict.from_list)
  |> result.map_error(Rights)
}

pub fn role_of(
  roles: Dict(String, rights.RoleChange),
  id: String,
) -> Option(rights.Role) {
  dict.get(roles, id)
  |> option.from_result
  |> option.then(fn(change) { change.role })
}

pub fn find(
  everybody: people.Store,
  member: String,
) -> Result(people.Listed, Stop) {
  use listed <- result.try(
    people.everybody(everybody) |> result.map_error(People),
  )
  list.find(listed, fn(listed) { listed.person.id == member })
  |> result.replace_error(People(people.UnknownPerson))
}

pub fn listed_fields(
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
    #("name", json.string(team_roles.label(person))),
    #("subject", json.string(person.subject)),
    // The same name or subject at another provider is somebody else.
    #("issuer", json.string(person.issuer)),
    #("access", json.string(access)),
    #("administrator", json.bool(role == Some(rights.Lead))),
    #("operator", json.bool(role == Some(rights.Operator))),
    #("auditor", json.bool(role == Some(rights.Auditor))),
    #(
      "first_seen_at",
      json.string(timestamp.to_rfc3339(created_at, calendar.utc_offset)),
    ),
  ]
}

pub fn entry(
  person: Person,
  action: String,
  target: String,
  outcome: audit.Outcome,
) -> audit.Action {
  record.action(audit.Person(person.id), None, action, target, outcome)
}

/// Whatever was changed is rolled back already, so the denial is recorded here.
pub fn refuse(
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
