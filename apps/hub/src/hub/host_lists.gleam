//// The lists of hosts that sandboxes may reach, as a person reads and changes
//// them through the public API (ADR-0083). Only an administrator changes one;
//// whoever manages a team sees its list. A list and its entry in the action log
//// are stored together.

import audit
import egress
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/record
import hub/sandbox_record
import people.{type Person}
import rights
import storage

const changed = "sandbox.hosts.changed"

const read_action = "sandbox.hosts.read"

/// Whose list it is.
pub type Scope {
  Company
  /// By the name in the path, which is the text of the caller.
  Team(name: String)
}

pub type Editing {
  MayChange
  MayNotChange
}

/// `hosts` is `None` when the scope has no list of its own.
pub type Shown {
  Shown(hosts: Option(List(String)), editing: Editing)
}

/// Why a list was not given or not changed.
pub type Failure {
  /// Not for this person, or there is no such team.
  NotAllowed
  Rights(rights.Refusal)
  Database(storage.Failure)
}

/// A refused reading is recorded.
pub fn read(
  ctx: Context,
  person: Person,
  scope: Scope,
) -> Result(Shown, Failure) {
  let outcome = find(ctx, person, scope)
  record_refusal(ctx, person, read_action, scope, outcome)
  outcome
}

fn find(ctx: Context, person: Person, scope: Scope) -> Result(Shown, Failure) {
  let store = rights.postgres(ctx.db)
  use editing <- result.try(editing(store, person))
  use _ <- result.try(case scope, editing {
    Company, MayNotChange -> Error(NotAllowed)
    Company, MayChange -> Ok(Nil)
    // Whoever may list the roles of a team sees its list.
    Team(_), MayChange | Team(_), MayNotChange ->
      rights.list_roles(store, scope: key(scope), person: person.id)
      |> result.map_error(Rights)
      |> result.replace(Nil)
  })
  egress.find(ctx.db, key(scope))
  |> result.map_error(Database)
  |> result.map(Shown(_, editing))
}

/// `None` takes the list away. A refusal is recorded.
pub fn change(
  ctx: Context,
  person: Person,
  scope: Scope,
  hosts: Option(List(String)),
) -> Result(Nil, Failure) {
  let outcome = store(ctx, person, scope, hosts)
  record_refusal(ctx, person, changed, scope, outcome)
  outcome
}

/// The name in the path is the text of the caller and is not kept.
fn record_refusal(
  ctx: Context,
  person: Person,
  action: String,
  scope: Scope,
  outcome: Result(value, Failure),
) -> Nil {
  case outcome {
    Error(NotAllowed)
    | Error(Rights(rights.NotFound))
    | Error(Rights(rights.Denied))
    | Error(Rights(rights.Invalid(_))) -> {
      let target = case scope {
        Company -> "company"
        Team(_) -> "team"
      }
      let who = audit.Person(person.id)
      record.keep(ctx, record.action(who, None, action, target, audit.Denied))
    }
    Ok(_)
    | Error(Rights(rights.TeamExists))
    | Error(Rights(rights.RoleChanged))
    | Error(Rights(rights.LastAdministrator))
    | Error(Rights(rights.AdministratorExists))
    | Error(Rights(rights.TryAgain))
    | Error(Rights(rights.Failed(_)))
    | Error(Database(_)) -> Nil
  }
}

fn key(scope: Scope) -> String {
  case scope {
    Company -> egress.company
    Team(name:) -> "team/" <> name
  }
}

fn editing(store: rights.Store, person: Person) -> Result(Editing, Failure) {
  use managed <- result.map(
    rights.management(store, person: person.id) |> result.map_error(Rights),
  )
  case managed.team_creation {
    rights.Permitted -> MayChange
    rights.NotPermitted -> MayNotChange
  }
}

fn store(
  ctx: Context,
  person: Person,
  scope: Scope,
  hosts: Option(List(String)),
) -> Result(Nil, Failure) {
  use tx <- storage.transaction(ctx.db, on_failure: Database)
  let store = rights.in_transaction(tx)
  use editing <- result.try(editing(store, person))
  use _ <- result.try(case editing {
    MayChange -> Ok(Nil)
    MayNotChange -> Error(NotAllowed)
  })
  use exists <- result.try(
    rights.scope_exists(store, scope: key(scope)) |> result.map_error(Rights),
  )
  use _ <- result.try(case exists {
    True -> Ok(Nil)
    False -> Error(NotAllowed)
  })
  use _ <- result.try(
    egress.set(tx, key(scope), hosts) |> result.map_error(Database),
  )
  audit.record_action(tx, entry(person, key(scope), hosts))
  |> result.map_error(Database)
}

fn entry(
  person: Person,
  target: String,
  hosts: Option(List(String)),
) -> audit.Action {
  let named =
    option.unwrap(hosts, [])
    |> list.index_map(fn(host, index) {
      #("host." <> int.to_string(index), sandbox_record.host_fact(host))
    })
  let kind = case hosts {
    None -> "removed"
    Some(_) -> "set"
  }
  let facts = [
    #("list", audit.Code(kind)),
    #("hosts", audit.Number(list.length(named))),
    ..named
  ]
  audit.Action(
    ..record.action(audit.Person(person.id), None, changed, target, audit.Done),
    facts: dict.from_list(facts),
  )
}
