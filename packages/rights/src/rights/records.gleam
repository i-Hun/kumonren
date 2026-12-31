//// The entries that changes of roles leave in the action log. Scopes, people
//// and roles are codes; a team name follows the same rule.

import audit
import gleam/dict
import gleam/io
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import rights/domain
import rights/ports
import storage

/// Who is written as the actor of a change that no person made.
/// Who is written as the author of the role that `emergency on` gives.
pub const emergency = "emergency"

pub const installation = "installation"

/// Who is written as the one who changed a role as the company directory says.
/// In the action log it is the installation.
pub const directory = "directory"

/// The name of the entry for a new team.
pub const team_created = "team.created"

/// The name of the entry for a role that was given, changed or taken away.
pub const role_changed = "role.changed"

/// In the transaction of the change.
pub fn changed(
  transaction: pog.Connection,
  name: String,
  by by: String,
  scope scope: String,
  member member: Option(String),
  role role: Option(domain.Role),
) -> Result(Nil, ports.StoreError) {
  audit.record_action(
    transaction,
    entry(name, by, scope, member, role, audit.Done),
  )
  |> result.map_error(fn(failure) {
    case failure {
      storage.Unavailable -> ports.StoreUnavailable
      storage.Constraint(name:) ->
        ports.StoreDefect(detail: "constraint " <> name)
      storage.Defect(detail:) -> ports.StoreDefect(detail:)
    }
  })
}

/// After the refused change was rolled back. The refusal stands also when the
/// entry cannot be written; that is only logged.
pub fn refused(
  database: pog.Connection,
  outcome: Result(value, ports.StoreError),
  name: String,
  by by: String,
  scope scope: String,
  member member: Option(String),
  role role: Option(domain.Role),
) -> Result(value, ports.StoreError) {
  case outcome {
    Error(ports.Refused(refusal)) ->
      case refusal {
        domain.Denied -> {
          let entry = entry(name, by, scope, member, role, audit.Denied)
          case audit.record_action(database, entry) {
            Ok(Nil) -> Nil
            Error(_) ->
              io.println_error("audit: a refused change was not recorded")
          }
        }
        domain.Invalid(_)
        | domain.NotFound
        | domain.TeamExists
        | domain.RoleChanged
        | domain.LastAdministrator
        | domain.AdministratorExists -> Nil
      }
    Ok(_) | Error(ports.StoreUnavailable) | Error(ports.StoreDefect(_)) -> Nil
  }
  outcome
}

fn entry(
  name: String,
  by: String,
  scope: String,
  member: Option(String),
  role: Option(domain.Role),
  outcome: audit.Outcome,
) -> audit.Action {
  let actor = case by == installation || by == directory {
    True -> audit.Installation
    False -> audit.Person(by)
  }
  let facts = case member {
    Some(member) -> [
      #("member", audit.Code(member)),
      #(
        "role",
        audit.Code(
          option.map(role, domain.role_to_text) |> option.unwrap("none"),
        ),
      ),
    ]
    None -> []
  }
  audit.Action(
    actor:,
    on_behalf_of: None,
    name:,
    target: scope,
    outcome:,
    facts: dict.from_list(facts),
  )
}
