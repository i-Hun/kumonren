//// What an operator does from the command line, without the serving hub.

import audit
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/action_log
import hub/agent_distribution
import hub/emergency
import hub/erase
import hub/first_administrator
import hub/kept_objects
import hub/maintenance
import hub/mattermost/inbox
import hub/mattermost/settings as mattermost_settings
import hub/people_list
import hub/platform_import/hermes
import hub/platform_import/run as platform_import
import hub/restore
import hub/retention_setting
import hub/setup/environment as setup_environment
import hub/shut_out
import hub/spend_limits
import hub/spending
import hub/tasks_api
import hub/team_board/shared
import hub/turn_sandbox
import jobs
import people
import pog
import rights
import sessions
import simplifile
import storage
import task_changes

/// What the arguments ask for. Ids and names are not checked yet.
pub type Command {
  ListPeople
  NameAdministrator(person_id: String)
  Disable(person_id: String)
  Enable(person_id: String)
  /// Switches the emergency account.
  Emergency(on: Bool)
  /// The content of this person goes for good.
  Erase(person_id: String)
  Spend(detail: SpendDetail)
  Limits
  /// `None` removes the limit.
  LimitPerson(id: String, micro: Option(Int), every: spend_limits.Every)
  LimitTeam(name: String, limit_micro: Option(Int), every: spend_limits.Every)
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
  /// Takes over another platform from a file, `hub/platform_import/run`.
  Import(file: String)
  /// Takes over one person from Hermes, `hub/platform_import/hermes`.
  ImportHermes(person_id: String, file: String)
  AgentDistribution(agent_distribution.Command)
  PinChange(person: String, task: String, file: String)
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
  NotShutOut(shut_out.Failure)
  NotSwitched(emergency.Failure)
  /// Some of it may be erased already.
  NotErased(erase.Failure)
  /// The person is unknown, waiting, disabled or has to sign in first.
  PersonNotActive
  RightsRefused(rights.Refusal)
  AdministratorNotNamed(first_administrator.Refusal)
  /// Whoever is named as the administrator may not do this.
  NotAllowed
  /// Not allowed, and the refusal is not in the action log.
  RefusalNotRecorded(storage.Failure)
  SpendingFailed(spending.Failure)
  LogNotRead(storage.Failure)
  SandboxesNotListed(storage.Failure)
  ObjectsNotListed(kept_objects.Failure)
  /// The last runs of the scheduled tasks.
  RunsNotRead(jobs.Failure)
  RestoreFailed(restore.Failure)
  ImportFailed(platform_import.Failure)
  DistributionFailed(agent_distribution.Refusal)
  FileNotRead(path: String, reason: simplifile.FileError)
  ChangeNotPinned(task_changes.Failure)
}

/// The arguments after the name of the program. Nothing is read or written.
pub fn parse(arguments: List(String)) -> Result(Command, ParseError) {
  case arguments {
    ["people"] -> Ok(ListPeople)
    ["administrator", person_id] -> Ok(NameAdministrator(person_id:))
    ["disable", person_id] -> Ok(Disable(person_id:))
    ["enable", person_id] -> Ok(Enable(person_id:))
    ["emergency", "on"] -> Ok(Emergency(on: True))
    ["emergency", "off"] -> Ok(Emergency(on: False))
    ["erase", person_id] -> Ok(Erase(person_id:))
    ["spend"] -> Ok(Spend(detail: Totals))
    ["spend", "turns"] -> Ok(Spend(detail: EachTurn))
    ["limits"] -> Ok(Limits)
    ["limit", "person", person_id, micro, ..] -> {
      use every <- result.try(every(arguments))
      amount(micro) |> result.map(LimitPerson(person_id, _, every))
    }
    ["limit", "team", name, micro, ..] -> {
      use every <- result.try(every(arguments))
      amount(micro) |> result.map(LimitTeam(name, _, every))
    }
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
    ["objects"] -> Ok(Objects)
    ["maintenance"] -> Ok(Maintenance)
    ["rights-now"] -> Ok(RightsNow)
    ["import", file] -> Ok(Import(file))
    ["import-hermes", person_id, file] -> Ok(ImportHermes(person_id:, file:))
    ["pin-change", person, task, file] -> Ok(PinChange(person, task, file))
    ["restored", "--without-rights"] -> Ok(Restored(None))
    // A mistyped option is not the name of a file.
    ["restored", "-" <> _] -> Error(UnknownCommand(arguments))
    ["restored", file] -> Ok(Restored(Some(file)))
    _ ->
      agent_distribution.parse(arguments)
      |> result.map(AgentDistribution)
      |> result.replace_error(UnknownCommand(arguments))
  }
}

fn amount(text: String) -> Result(Option(Int), ParseError) {
  case text {
    "none" -> Ok(None)
    _ -> number(text) |> result.map(Some)
  }
}

fn every(arguments: List(String)) -> Result(spend_limits.Every, ParseError) {
  spending.every(list.drop(arguments, 4))
  |> option.to_result(UnknownCommand(arguments))
}

fn number(text: String) -> Result(Int, ParseError) {
  int.parse(text) |> result.replace_error(NotANumber(text))
}

/// The text to print. After an `Error` nothing has changed, except that `erase`
/// may have done a part.
pub fn run(
  database: pog.Connection,
  command: Command,
) -> Result(String, Failure) {
  case command {
    ListPeople -> people_list.list(database) |> result.map_error(PersonRefused)
    NameAdministrator(person_id:) ->
      first_administrator.appoint(database, person_id)
      |> result.replace(person_id <> " is the administrator.")
      |> result.map_error(AdministratorNotNamed)
    Disable(person_id:) ->
      shut_out.disable(database, person_id) |> result.map_error(NotShutOut)
    Enable(person_id:) ->
      shut_out.enable(database, person_id) |> result.map_error(PersonRefused)
    Emergency(on:) ->
      emergency.switch(database, on:, company: emergency.company_configured())
      |> result.map_error(NotSwitched)
    Erase(person_id:) -> {
      let turns = sessions.postgres_turns(database)
      erase.person(database, turns, person_id, by: audit.Installation)
      |> result.map(fn(count) {
        "erased "
        <> person_id
        <> ": "
        <> int.to_string(count)
        <> " conversations. A running hub removes their disk."
      })
      |> result.map_error(NotErased)
    }
    Spend(detail: Totals) ->
      spending.report(database) |> result.map_error(SpendingFailed)
    Spend(detail: EachTurn) ->
      spending.turns(database) |> result.map_error(SpendingFailed)
    Limits -> spending.limits(database) |> result.map_error(SpendingFailed)
    LimitPerson(id:, micro:, every:) ->
      spending.limit_person(database, id, micro, every)
      |> result.map_error(SpendingFailed)
    LimitTeam(name:, limit_micro:, every:) ->
      spending.limit_team(database, name, limit_micro, every)
      |> result.map_error(SpendingFailed)
    Settle(request_id:, model:, input_tokens:, output_tokens:, cost_micro:) ->
      spending.settle(
        database,
        request_id,
        model,
        input_tokens,
        output_tokens,
        cost_micro,
      )
      |> result.map_error(SpendingFailed)
    AddToTeam(admin_id:, name:, person_id:) ->
      add_to_team(database, admin_id, name, person_id)
    ListActions(after:) ->
      action_log.list(database, after) |> result.map_error(LogNotRead)
    Sandboxes ->
      turn_sandbox.to_copy(database) |> result.map_error(SandboxesNotListed)
    Objects ->
      kept_objects.for_copy(database) |> result.map_error(ObjectsNotListed)
    Maintenance ->
      maintenance.report(
        database,
        maintenance.tasks(retention_setting.keep_all),
      )
      |> result.map_error(RunsNotRead)
    RightsNow -> restore.rights_now(database) |> result.map_error(RestoreFailed)
    Restored(rights_file:) ->
      restore.restored(database, rights_file) |> result.map_error(RestoreFailed)
    Import(file:) ->
      platform_import.command(
        database,
        file,
        platform_import.Hub(
          agent: shared.agent,
          chat_overlap_ms: inbox.overlap_ms,
          chats: mattermost_settings.named(setup_environment.in_effect(database)),
        ),
      )
      |> result.map_error(ImportFailed)
    ImportHermes(person_id:, file:) ->
      hermes.command(database, person_id, file)
      |> result.map_error(ImportFailed)
    AgentDistribution(command) ->
      agent_distribution.command(database, command)
      |> result.map_error(DistributionFailed)
    PinChange(person, task, file) -> {
      use text <- result.try(
        simplifile.read(file) |> result.map_error(FileNotRead(file, _)),
      )
      task_changes.pin(database, tasks_api.board_of(person), task, text)
      |> result.map_error(ChangeNotPinned)
      |> result.replace("Pinned change for " <> task)
    }
  }
}

/// Creates the team when there is none and makes the person a member. Whoever
/// has a role in it already keeps that one.
fn add_to_team(
  database: pog.Connection,
  admin_id: String,
  name: String,
  person_id: String,
) -> Result(String, Failure) {
  let added =
    storage.transaction(database, on_failure: Broken, run: fn(transaction) {
      join_team(transaction, admin_id, name, person_id)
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
      case audit.record_action(database, entry) {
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

/// The person is checked last, under the lock that `disable` takes to remove
/// roles: who is shut out meanwhile is seen here or loses the role afterwards.
fn join_team(
  transaction: pog.Connection,
  admin_id: String,
  name: String,
  person_id: String,
) -> Result(String, Stopped) {
  let store = rights.in_transaction(transaction)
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
  use joined <- result.try(case role {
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
  })
  use active <- result.try(
    people.is_active(people.in_transaction(transaction), person_id:)
    |> result.map_error(fn(refusal) { Told(PersonRefused(refusal)) }),
  )
  case active {
    True -> Ok(joined)
    False -> Error(Told(PersonNotActive))
  }
}
