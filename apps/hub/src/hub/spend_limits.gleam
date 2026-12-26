//// The limits of people and teams as a person reads and changes them, and the
//// warning before one is reached. Only an administrator changes a limit; a lead
//// sees that of their team (ADR-0105). A change and its entry in the action log
//// are stored together.

import audit
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/record
import hub/spend_report_view.{type Sees}
import people.{type Person}
import rights
import spend_report
import storage
import usage

/// From this part of a limit on, in percent, its owner is warned.
const warn_from = 80

pub type Kind {
  OfPerson
  OfTeam
}

pub type Limit {
  Limit(
    kind: Kind,
    /// The id of the person or the name of the team.
    id: String,
    name: String,
    limit_micro: Option(Int),
    used_micro: Int,
  )
}

/// Whose limit is near.
pub type Whose {
  OwnLimit
  TeamLimit(name: String)
  /// The budget of everything, for an administrator.
  InstallationLimit
}

pub type State {
  Near
  Reached
}

pub type Warning {
  Warning(whose: Whose, state: State)
}

/// Why no limit was read or changed.
pub type Failure {
  /// Only an administrator changes a limit.
  Forbidden
  UnknownPerson
  UnknownTeam
  Rights(rights.Refusal)
  People(people.Refusal)
  Money(usage.Refusal)
  Database(storage.Failure)
}

/// The limits that the person may see, and whether they may change them.
pub fn list(
  context: Context,
  person: Person,
) -> Result(#(Bool, List(Limit)), Failure) {
  use seen <- result.try(
    spend_report_view.sees(context, person) |> result.map_error(Rights),
  )
  use names <- result.try(
    spend_report_view.names(context) |> result.map_error(People),
  )
  let persons = case seen.company {
    True ->
      dict.to_list(names)
      |> list.sort(fn(a, b) { string.compare(a.1, b.1) })
    False -> [
      #(person.id, dict.get(names, person.id) |> result.unwrap(person.name)),
    ]
  }
  use people_limits <- result.try(limits_of(
    context,
    OfPerson,
    "person/",
    spend_report.ByPerson,
    persons,
  ))
  use team_limits <- result.map(limits_of(
    context,
    OfTeam,
    "team/",
    spend_report.ByTeam,
    list.map(seen.teams, fn(team) { #(team, team) }),
  ))
  #(seen.company, list.append(people_limits, team_limits))
}

/// `of` is the id and the name of each.
fn limits_of(
  context: Context,
  kind: Kind,
  prefix: String,
  key: spend_report.Key,
  of: List(#(String, String)),
) -> Result(List(Limit), Failure) {
  use capped <- result.try(used(
    context,
    list.map(of, fn(one) { prefix <> one.0 }),
  ))
  // What has no limit has no count of its own, so the report says it.
  use spent <- result.map(
    spend_report.read(context.db, period: context.period, of: None, by: key)
    |> result.map_error(Database),
  )
  let spent =
    list.map(spent, fn(row) { #(row.key, row.settled_micro + row.held_micro) })
    |> dict.from_list
  use #(id, name) <- list.map(of)
  case dict.get(capped, prefix <> id) {
    Ok(#(limit, used)) -> Limit(kind, id, name, Some(limit), used)
    Error(Nil) -> {
      let used = dict.get(spent, prefix <> id) |> result.unwrap(0)
      Limit(kind, id, name, None, used)
    }
  }
}

/// `#(limit_micro, used_micro)` by account, of those that have a limit.
fn used(
  context: Context,
  accounts: List(String),
) -> Result(Dict(String, #(Int, Int)), Failure) {
  usage.used(context.db, accounts, context.period)
  |> result.map_error(Database)
  |> result.map(fn(rows) {
    list.map(rows, fn(row) { #(row.0, #(row.1, row.2)) }) |> dict.from_list
  })
}

/// The limits that stop this person, or will soon. It names no amounts: a member
/// does not see what their team spent.
pub fn warnings(
  context: Context,
  person: Person,
  seen: Sees,
) -> Result(List(Warning), Failure) {
  use scopes <- result.try(
    context.conversations.scopes(person.id) |> result.map_error(Rights),
  )
  let accounts = [
    #("person/" <> person.id, OwnLimit),
    ..list.filter_map(scopes, fn(scope) {
      case scope {
        "team/" <> name -> Ok(#(scope, TeamLimit(name)))
        _ -> Error(Nil)
      }
    })
  ]
  use capped <- result.try(used(
    context,
    list.map(accounts, fn(account) { account.0 }),
  ))
  use installation <- result.map(case seen.company {
    False -> Ok([])
    True ->
      usage.budget(context.db, context.account, context.period)
      |> result.map_error(Database)
      |> result.map(fn(budget) {
        case budget {
          Some(usage.Budget(limit_micro:, reserved_micro:, settled_micro:)) ->
            warning(
              InstallationLimit,
              limit_micro,
              reserved_micro + settled_micro,
            )
          None -> []
        }
      })
  })
  list.flat_map(accounts, fn(account) {
    case dict.get(capped, account.0) {
      Ok(#(limit, used)) -> warning(account.1, limit, used)
      Error(Nil) -> []
    }
  })
  |> list.append(installation)
}

fn warning(whose: Whose, limit: Int, used: Int) -> List(Warning) {
  case used >= limit, used * 100 >= limit * warn_from {
    True, _ -> [Warning(whose, Reached)]
    False, True -> [Warning(whose, Near)]
    False, False -> []
  }
}

/// `None` removes the limit.
pub fn set(
  context: Context,
  person: Person,
  kind: Kind,
  id: String,
  limit_micro: Option(Int),
) -> Result(Nil, Failure) {
  let outcome = store(context, person, kind, id, limit_micro)
  case outcome {
    Error(Forbidden) -> {
      let who = audit.Person(person.id)
      let target = case kind {
        OfPerson -> "person"
        OfTeam -> "team"
      }
      record.keep(
        context,
        record.action(who, None, "limit.set", target, audit.Denied),
      )
    }
    Ok(Nil)
    | Error(UnknownPerson)
    | Error(UnknownTeam)
    | Error(Rights(_))
    | Error(People(_))
    | Error(Money(_))
    | Error(Database(_)) -> Nil
  }
  outcome
}

fn store(
  context: Context,
  person: Person,
  kind: Kind,
  id: String,
  limit_micro: Option(Int),
) -> Result(Nil, Failure) {
  use tx <- storage.transaction(context.db, on_failure: Database)
  let store = rights.in_transaction(tx)
  use managed <- result.try(
    rights.management(store, person: person.id) |> result.map_error(Rights),
  )
  use _ <- result.try(case managed.team_creation {
    rights.Permitted -> Ok(Nil)
    rights.NotPermitted -> Error(Forbidden)
  })
  use account <- result.try(case kind {
    OfPerson -> {
      // Read in this transaction: a second connection could wait for this one.
      use everybody <- result.try(
        people.everybody(people.in_transaction(tx))
        |> result.map_error(People),
      )
      case list.any(everybody, fn(listed) { listed.person.id == id }) {
        True -> Ok("person/" <> id)
        False -> Error(UnknownPerson)
      }
    }
    OfTeam -> {
      use exists <- result.try(
        rights.scope_exists(store, scope: "team/" <> id)
        |> result.map_error(Rights),
      )
      case exists {
        True -> Ok("team/" <> id)
        False -> Error(UnknownTeam)
      }
    }
  })
  use _ <- result.try(
    usage.set_limit(
      usage.limits_in(usage.postgres(context.db), tx),
      account:,
      period: context.period,
      limit_micro:,
    )
    |> result.map_error(Money),
  )
  let #(name, facts) = case limit_micro {
    Some(limit) -> #("limit.set", [#("limit_micro", audit.Number(limit))])
    None -> #("limit.removed", [])
  }
  let entry =
    record.action(audit.Person(person.id), None, name, account, audit.Done)
  audit.record_action(
    tx,
    audit.Action(
      ..entry,
      facts: dict.from_list([#("period", audit.Code(context.period)), ..facts]),
    ),
  )
  |> result.map_error(Database)
}
