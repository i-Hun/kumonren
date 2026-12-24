//// What whoever runs the installation does from the command line: to its people
//// (`people`, `administrator ID`, `disable ID`, `enable ID`, `team ...`) and,
//// through `hub/spending`, to their limits and spend; `audit [AFTER_ID]`
//// prints the action log. `sandboxes` names the disks that a backup copies;
//// `rights-now` and `restored` are those of `hub/restore`. The database password is
//// the only right that is asked for.

import audit
import gleam/bool
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/action_log
import hub/restore
import hub/spending
import people
import pog
import rights
import sessions
import storage

/// Who is written in the record of the rights.
const installation = "installation"

/// What the arguments ask for. Ids and names are not checked yet.
pub type Command {
  ListPeople
  NameAdministrator(person_id: String)
  Disable(person_id: String)
  Enable(person_id: String)
  Spend(detail: SpendDetail)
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
  /// The newest rights, to keep beside the backups.
  RightsNow
  /// Makes a restored database safe to run. `None`: without a rights file.
  Restored(rights_file: Option(String))
}

/// What `spend` prints: the totals, or a line for each turn.
pub type SpendDetail {
  Totals
  EachTurn
}

/// Why the arguments are no command.
pub type ParseError {
  UnknownCommand(arguments: List(String))
  NotANumber(text: String)
}

/// Why nothing has changed.
pub type Failure {
  NotStored(storage.Failure)
  PersonRefused(people.Refusal)
  /// The person is unknown, disabled or has to sign in first.
  PersonNotActive
  RightsRefused(rights.Refusal)
  AdministratorNotNamed(rights.Refusal)
  /// Whoever is named as the administrator may not do this.
  NotAllowed
  /// Not allowed, and the refusal is not in the action log.
  RefusalNotRecorded(storage.Failure)
  SpendingFailed(spending.Failure)
  LogNotRead(storage.Failure)
  SandboxesNotListed(storage.Failure)
  RestoreFailed(restore.Failure)
}

/// The arguments after the name of the program. Nothing is read or written.
pub fn parse(arguments: List(String)) -> Result(Command, ParseError) {
  case arguments {
    ["people"] -> Ok(ListPeople)
    ["administrator", person_id] -> Ok(NameAdministrator(person_id:))
    ["disable", person_id] -> Ok(Disable(person_id:))
    ["enable", person_id] -> Ok(Enable(person_id:))
    ["spend"] -> Ok(Spend(detail: Totals))
    ["spend", "turns"] -> Ok(Spend(detail: EachTurn))
    ["limits"] -> Ok(Limits)
    ["limit", "person", person_id, micro] ->
      amount(micro) |> result.map(LimitPerson(person_id, _))
    ["limit", "team", name, micro] ->
      amount(micro) |> result.map(LimitTeam(name, _))
    ["settle", request_id, model, input, output, cost] -> {
      use input <- result.try(number(input))
      use output <- result.try(number(output))
      use cost <- result.map(number(cost))
      Settle(request_id, model, input, output, cost)
    }
    ["team", admin_id, name, person_id] ->
      Ok(AddToTeam(admin_id:, name:, person_id:))
    ["audit"] -> Ok(ListActions(0))
    ["audit", after] -> number(after) |> result.map(ListActions)
    ["sandboxes"] -> Ok(Sandboxes)
    ["rights-now"] -> Ok(RightsNow)
    ["restored", "--without-rights"] -> Ok(Restored(None))
    // A mistyped option is not the name of a file.
    ["restored", "-" <> _] -> Error(UnknownCommand(arguments))
    ["restored", file] -> Ok(Restored(Some(file)))
    _ -> Error(UnknownCommand(arguments))
  }
}

fn amount(text: String) -> Result(Option(Int), ParseError) {
  case text {
    "none" -> Ok(None)
    _ -> number(text) |> result.map(Some)
  }
}

fn number(text: String) -> Result(Int, ParseError) {
  int.parse(text) |> result.replace_error(NotANumber(text))
}

/// The text to print. After an `Error` nothing has changed.
pub fn run(db: pog.Connection, command: Command) -> Result(String, Failure) {
  case command {
    ListPeople ->
      people.everybody(people.postgres(db))
      |> result.map(fn(everybody) {
        list.map(everybody, line) |> string.join("\n")
      })
      |> result.map_error(PersonRefused)
    NameAdministrator(person_id:) -> name_administrator(db, person_id)
    Disable(person_id:) -> disable(db, person_id)
    Enable(person_id:) ->
      people.enable(people.postgres(db), person_id:)
      |> result.replace(
        person_id <> " may sign in again. Their roles do not come back.",
      )
      |> result.map_error(PersonRefused)
    Spend(detail: Totals) ->
      spending.report(db) |> result.map_error(SpendingFailed)
    Spend(detail: EachTurn) ->
      spending.turns(db) |> result.map_error(SpendingFailed)
    Limits -> spending.limits(db) |> result.map_error(SpendingFailed)
    LimitPerson(person_id:, limit_micro:) ->
      spending.limit_person(db, person_id, limit_micro)
      |> result.map_error(SpendingFailed)
    LimitTeam(name:, limit_micro:) ->
      spending.limit_team(db, name, limit_micro)
      |> result.map_error(SpendingFailed)
    Settle(request_id:, model:, input_tokens:, output_tokens:, cost_micro:) ->
      spending.settle(
        db,
        request_id,
        model,
        input_tokens,
        output_tokens,
        cost_micro,
      )
      |> result.map_error(SpendingFailed)
    AddToTeam(admin_id:, name:, person_id:) ->
      add_to_team(db, admin_id, name, person_id)
    ListActions(after:) ->
      action_log.list(db, after) |> result.map_error(LogNotRead)
    Sandboxes ->
      sessions.sandbox_operations.personal(db)
      |> result.map(string.join(_, "\n"))
      |> result.map_error(SandboxesNotListed)
    RightsNow -> restore.rights_now(db) |> result.map_error(RestoreFailed)
    Restored(rights_file:) ->
      restore.restored(db, rights_file) |> result.map_error(RestoreFailed)
  }
}

/// Creates the team when there is none and makes the person a member. Whoever
/// has a role in it already keeps that one.
fn add_to_team(
  db: pog.Connection,
  admin_id: String,
  name: String,
  person_id: String,
) -> Result(String, Failure) {
  let added =
    storage.transaction(db, on_failure: Broken, run: fn(tx) {
      join_team(tx, admin_id, name, person_id)
    })
  case added {
    Ok(text) -> Ok(text)
    Error(Broken(failure)) -> Error(NotStored(failure))
    Error(Told(failure)) -> Error(failure)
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
        Ok(Nil) -> Error(NotAllowed)
        Error(failure) -> Error(RefusalNotRecorded(failure))
      }
    }
  }
}

type Stopped {
  Told(Failure)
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
      | rights.Failed(_) -> Told(RightsRefused(refusal))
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
    |> result.map_error(fn(refusal) { Told(PersonRefused(refusal)) }),
  )
  use <- bool.guard(!active, Error(Told(PersonNotActive)))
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
) -> Result(String, Failure) {
  use tx <- storage.transaction(db, on_failure: NotStored)
  use active <- result.try(
    people.is_active(people.in_transaction(tx), person_id:)
    |> result.map_error(PersonRefused),
  )
  use <- bool.guard(!active, Error(PersonNotActive))
  // The local user was the administrator before people of a company signed in,
  // and nobody can be the local user now.
  let store = rights.in_transaction(tx)
  use _ <- result.try(
    rights.remove_person(store, member: people.local_user.id, by: installation)
    |> result.map_error(RightsRefused),
  )
  rights.first_administrator(store, person: person_id)
  |> result.replace(person_id <> " is the administrator.")
  |> result.map_error(AdministratorNotNamed)
}

/// Access and roles go in one step or in none.
fn disable(db: pog.Connection, person_id: String) -> Result(String, Failure) {
  use tx <- storage.transaction(db, on_failure: NotStored)
  use _ <- result.try(
    people.disable(people.in_transaction(tx), person_id:)
    |> result.map_error(PersonRefused),
  )
  rights.remove_person(
    rights.in_transaction(tx),
    member: person_id,
    by: installation,
  )
  |> result.replace(person_id <> " is shut out and has no role any more.")
  |> result.map_error(RightsRefused)
}

/// For the terminal.
pub fn failure_to_string(failure: Failure) -> String {
  case failure {
    NotStored(failure) | LogNotRead(failure) | SandboxesNotListed(failure) ->
      string.inspect(failure)
    PersonRefused(refusal) -> person_refusal(refusal)
    PersonNotActive ->
      "this person is unknown, disabled or has to sign in first"
    RightsRefused(refusal) -> string.inspect(refusal)
    AdministratorNotNamed(refusal) -> not_named(refusal)
    NotAllowed -> "Denied"
    RefusalNotRecorded(failure) ->
      "Denied, and not recorded: " <> string.inspect(failure)
    SpendingFailed(failure) -> spending.failure_to_string(failure)
    RestoreFailed(failure) -> restore.failure_to_string(failure)
  }
}

fn not_named(refusal: rights.Refusal) -> String {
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
