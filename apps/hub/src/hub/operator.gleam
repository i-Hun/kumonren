//// What whoever runs the installation does from the command line: to its people
//// (`people`, `administrator ID`, `disable ID`, `enable ID`, `team ...`) and,
//// through `hub/spending`, to their limits and spend; `audit [AFTER_ID]`
//// prints the action log. `sandboxes` names the disks that a backup copies and
//// `objects` its objects;
//// `rights-now` and `restored` are those of `hub/restore`. The database password is
//// the only right that is asked for.

import api_keys
import audit
import gleam/bool
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/action_log
import hub/kept_objects
import hub/maintenance
import hub/record
import hub/restore
import hub/spending
import mcp_hub
import people
import pog
import rights
import sessions
import storage
import webhooks

/// Who is written in the record of the rights.
const installation = "installation"

pub type Command {
  ListPeople
  NameAdministrator(person_id: String)
  Disable(person_id: String)
  Enable(person_id: String)
  Spend(by_turn: Bool)
  Limits
  /// `None` removes the limit.
  LimitPerson(person_id: String, limit_micro: Option(Int))
  LimitTeam(name: String, limit_micro: Option(Int))
  Settle(
    request_id: String,
    model: String,
    input_tokens: Int,
    output_tokens: Int,
    cost_micro: Int,
  )
  AddToTeam(admin_id: String, name: String, person_id: String)
  /// The action log after this id.
  ListActions(after: Int)
  /// The sandboxes with a personal disk, one in a line.
  Sandboxes
  /// The objects that a copy of the bucket needs, one in a line.
  Objects
  /// The last run of every scheduled task.
  Maintenance
  /// The newest rights, to keep beside the backups.
  RightsNow
  /// Makes a restored database safe to run. `None`: without a rights file.
  Restored(rights_file: Option(String))
}

pub fn parse(arguments: List(String)) -> Result(Command, Nil) {
  case arguments {
    ["people"] -> Ok(ListPeople)
    ["administrator", person_id] -> Ok(NameAdministrator(person_id:))
    ["disable", person_id] -> Ok(Disable(person_id:))
    ["enable", person_id] -> Ok(Enable(person_id:))
    ["spend"] -> Ok(Spend(by_turn: False))
    ["spend", "turns"] -> Ok(Spend(by_turn: True))
    ["limits"] -> Ok(Limits)
    ["limit", "person", person_id, micro] ->
      amount(micro) |> result.map(LimitPerson(person_id, _))
    ["limit", "team", name, micro] ->
      amount(micro) |> result.map(LimitTeam(name, _))
    ["settle", request_id, model, input, output, cost] -> {
      use input <- result.try(int.parse(input))
      use output <- result.try(int.parse(output))
      use cost <- result.map(int.parse(cost))
      Settle(request_id, model, input, output, cost)
    }
    ["team", admin_id, name, person_id] ->
      Ok(AddToTeam(admin_id:, name:, person_id:))
    ["audit"] -> Ok(ListActions(0))
    ["audit", after] -> int.parse(after) |> result.map(ListActions)
    ["sandboxes"] -> Ok(Sandboxes)
    ["objects"] -> Ok(Objects)
    ["maintenance"] -> Ok(Maintenance)
    ["rights-now"] -> Ok(RightsNow)
    ["restored", "--without-rights"] -> Ok(Restored(None))
    // A mistyped option is not the name of a file.
    ["restored", "-" <> _] -> Error(Nil)
    ["restored", file] -> Ok(Restored(Some(file)))
    _ -> Error(Nil)
  }
}

fn amount(text: String) -> Result(Option(Int), Nil) {
  case text {
    "none" -> Ok(None)
    _ -> int.parse(text) |> result.map(Some)
  }
}

/// The text to print. After an `Error` nothing has changed.
pub fn run(db: pog.Connection, command: Command) -> Result(String, String) {
  case command {
    ListPeople ->
      people.everybody(people.postgres(db))
      |> result.map(fn(everybody) {
        list.map(everybody, line) |> string.join("\n")
      })
      |> result.map_error(person_refusal)
    NameAdministrator(person_id:) -> name_administrator(db, person_id)
    Disable(person_id:) -> disable(db, person_id)
    Enable(person_id:) ->
      people.enable(people.postgres(db), person_id:)
      |> result.replace(
        person_id <> " may sign in again. Their roles do not come back.",
      )
      |> result.map_error(person_refusal)
    Spend(by_turn: False) -> spending.report(db)
    Spend(by_turn: True) -> spending.turns(db)
    Limits -> spending.limits(db)
    LimitPerson(person_id:, limit_micro:) ->
      spending.limit_person(db, person_id, limit_micro)
    LimitTeam(name:, limit_micro:) -> spending.limit_team(db, name, limit_micro)
    Settle(request_id:, model:, input_tokens:, output_tokens:, cost_micro:) ->
      spending.settle(
        db,
        request_id,
        model,
        input_tokens,
        output_tokens,
        cost_micro,
      )
    AddToTeam(admin_id:, name:, person_id:) ->
      add_to_team(db, admin_id, name, person_id)
    ListActions(after:) -> action_log.list(db, after)
    Sandboxes ->
      sessions.sandbox_operations.personal(db)
      |> result.map(string.join(_, "\n"))
      |> result.map_error(string.inspect)
    Objects -> kept_objects.for_copy(db)
    Maintenance -> maintenance.report(db, maintenance.tasks())
    RightsNow -> restore.rights_now(db)
    Restored(rights_file:) -> restore.restored(db, rights_file)
  }
}

/// Creates the team when there is none and makes the person a member. Whoever
/// has a role in it already keeps that one.
fn add_to_team(
  db: pog.Connection,
  admin_id: String,
  name: String,
  person_id: String,
) -> Result(String, String) {
  let added =
    storage.transaction(db, on_failure: Broken, run: fn(tx) {
      join_team(tx, admin_id, name, person_id)
    })
  case added {
    Ok(text) -> Ok(text)
    Error(Broken(failure)) -> Error(string.inspect(failure))
    Error(Told(text)) -> Error(text)
    // The transaction is gone, and the refusal stays in the log.
    Error(Denied(change)) -> {
      let entry =
        audit.Action(
          actor: audit.Person(admin_id),
          on_behalf_of: None,
          name: change,
          target: "team/" <> name,
          outcome: audit.Denied,
          facts: dict.new(),
        )
      case audit.record_action(db, entry) {
        Ok(Nil) -> Error("Denied")
        Error(failure) ->
          Error("Denied, and not recorded: " <> string.inspect(failure))
      }
    }
  }
}

type Stopped {
  Told(String)
  Denied(change: String)
  Broken(storage.Failure)
}

/// The refusal of a change of rights; `change` names it in the action log.
fn refused(change: String) -> fn(rights.Refusal) -> Stopped {
  fn(refusal) {
    case refusal {
      rights.Denied -> Denied(change)
      rights.Invalid(_)
      | rights.NotFound
      | rights.TeamExists
      | rights.RoleChanged
      | rights.LastAdministrator
      | rights.AdministratorExists
      | rights.TryAgain
      | rights.Failed(_) -> Told(string.inspect(refusal))
    }
  }
}

fn join_team(
  tx: pog.Connection,
  admin_id: String,
  name: String,
  person_id: String,
) -> Result(String, Stopped) {
  use active <- result.try(
    people.is_active(people.in_transaction(tx), person_id:)
    |> result.map_error(fn(refusal) { Told(person_refusal(refusal)) }),
  )
  use <- bool.guard(
    !active,
    Error(Told("this person is unknown, disabled or has to sign in first")),
  )
  let store = rights.in_transaction(tx)
  let scope = "team/" <> name
  use exists <- result.try(
    rights.scope_exists(store, scope:)
    |> result.map_error(refused("team.created")),
  )
  use _ <- result.try(case exists {
    True -> Ok(Nil)
    False ->
      rights.create_team(store, team: name, person: admin_id)
      |> result.replace(Nil)
      |> result.map_error(refused("team.created"))
  })
  // Only those who may change the roles see them.
  use changes <- result.try(
    rights.list_roles(store, scope:, person: admin_id)
    |> result.map_error(refused("role.changed")),
  )
  let #(seen, role) =
    changes
    |> list.filter(fn(change) { change.member == person_id })
    |> list.fold(#(0, None), fn(last, change) {
      case change.number > last.0 {
        True -> #(change.number, change.role)
        False -> last
      }
    })
  case role {
    Some(_) -> Ok(person_id <> " belongs to " <> scope <> " already.")
    None ->
      rights.change_role(
        store,
        scope:,
        member: person_id,
        role: Some(rights.Member),
        seen:,
        person: admin_id,
      )
      |> result.replace(person_id <> " is a member of " <> scope <> ".")
      |> result.map_error(refused("role.changed"))
  }
}

/// People choose their names, so a name is quoted: it must not steer a terminal
/// or look like another line.
fn line(listed: people.Listed) -> String {
  let people.Listed(person:, status:) = listed
  let state = case status {
    people.Disabled -> "disabled"
    people.Active -> "active"
    people.MustSignIn -> "signed out"
  }
  [
    person.id,
    state,
    string.inspect(person.name),
    string.inspect(person.subject),
  ]
  |> string.join("  ")
}

fn name_administrator(
  db: pog.Connection,
  person_id: String,
) -> Result(String, String) {
  use tx <- storage.transaction(db, on_failure: string.inspect)
  use active <- result.try(
    people.is_active(people.in_transaction(tx), person_id:)
    |> result.map_error(person_refusal),
  )
  use <- bool.guard(
    !active,
    Error("this person is unknown, disabled or has to sign in first"),
  )
  // The local user was the administrator before people of a company signed in,
  // and nobody can be the local user now.
  let store = rights.in_transaction(tx)
  use _ <- result.try(
    rights.remove_person(store, member: people.local_user.id, by: installation)
    |> result.map_error(string.inspect),
  )
  rights.first_administrator(store, person: person_id)
  |> result.replace(person_id <> " is the administrator.")
  |> result.map_error(fn(refusal) {
    case refusal {
      rights.AdministratorExists ->
        "there is an administrator already, and only they appoint others"
      rights.Invalid(_)
      | rights.NotFound
      | rights.Denied
      | rights.TeamExists
      | rights.RoleChanged
      | rights.LastAdministrator
      | rights.TryAgain
      | rights.Failed(_) -> string.inspect(refusal)
    }
  })
}

/// Access, roles and keys go in one step or in none: those of programs and those
/// that the person has at MCP servers.
fn disable(db: pog.Connection, person_id: String) -> Result(String, String) {
  use done <- result.try(shut_out(db, person_id))
  // Once more: whoever came back from a provider before the commit still counted
  // as active and kept a key.
  mcp_hub.person_keys.forget(db, person_id)
  |> result.replace(done)
  |> result.map_error(string.inspect)
}

fn shut_out(db: pog.Connection, person_id: String) -> Result(String, String) {
  use tx <- storage.transaction(db, on_failure: string.inspect)
  use _ <- result.try(
    people.disable(people.in_transaction(tx), person_id:)
    |> result.map_error(person_refusal),
  )
  use _ <- result.try(revoke_keys(tx, person_id))
  use _ <- result.try(
    mcp_hub.person_keys.forget(tx, person_id)
    |> result.map_error(string.inspect),
  )
  rights.remove_person(
    rights.in_transaction(tx),
    member: person_id,
    by: installation,
  )
  |> result.replace(
    person_id
    <> " is shut out and has no role or key any more. Keys of teams that they made still work.",
  )
  |> result.map_error(string.inspect)
}

/// Enabling the person again brings no key back.
fn revoke_keys(tx: pog.Connection, person_id: String) -> Result(Nil, String) {
  use revoked <- result.try(
    api_keys.revoke_of(tx, owner: api_keys.Person(person_id))
    |> result.map_error(string.inspect),
  )
  use id <- list.try_each(revoked)
  use Nil <- result.try(
    webhooks.turn_off(tx, key_id: id) |> result.map_error(string.inspect),
  )
  let entry =
    record.action(
      audit.Installation,
      Some(person_id),
      "key.revoked",
      "key/" <> id,
      audit.Allowed,
    )
  audit.record_action(tx, entry) |> result.map_error(string.inspect)
}

fn person_refusal(refusal: people.Refusal) -> String {
  case refusal {
    people.UnknownPerson -> "no such person"
    people.LocalUser -> "the local user cannot be shut out"
    people.TryAgain(detail:) -> "no answer: " <> detail
    people.NotSignedIn
    | people.AttemptRefused
    | people.ProviderRefused(_)
    | people.PersonDisabled
    | people.Failed(_) -> string.inspect(refusal)
  }
}
