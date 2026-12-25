//// The commands for spend and limits. Amounts are microdollars, and settled
//// and unsettled money are never added together.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context
import people
import pog
import rights
import usage

const columns = "requests  settled_micro  unsettled_micro"

/// By person, by team, by key of a program and by model, then the unsettled
/// requests.
pub fn report(db: pog.Connection) -> Result(String, String) {
  use accounts <- result.try(spend(db, usage.ByAccount))
  use models <- result.try(spend(db, usage.ByModel))
  use unsettled <- result.try(
    usage.unsettled(db) |> result.map_error(string.inspect),
  )
  use names <- result.map(names(db))
  let of = fn(kind) {
    list.filter(accounts, fn(row) { string.starts_with(row.key, kind) })
  }
  let others =
    list.filter(accounts, fn(row) {
      !string.starts_with(row.key, "team/")
      && !string.starts_with(row.key, "key/")
    })
  let named = fn(kind) {
    list.map(of(kind), fn(row) { line(string.replace(row.key, kind, ""), row) })
  }
  [
    ["by person: id  name  " <> columns],
    list.map(others, person_line(names, _)),
    ["", "by team: name  " <> columns],
    named("team/"),
    ["", "by key: id  " <> columns],
    named("key/"),
    ["", "by model: name  " <> columns],
    list.map(models, fn(row) { line(row.key, row) }),
    ["", "unsettled: request  turn  route  maximum_micro  age_seconds"],
    list.map(unsettled, unsettled_line),
  ]
  |> list.flatten
  |> string.join("\n")
}

pub fn turns(db: pog.Connection) -> Result(String, String) {
  use rows <- result.map(spend(db, usage.ByTurn))
  ["by turn: id  " <> columns, ..list.map(rows, fn(row) { line(row.key, row) })]
  |> string.join("\n")
}

pub fn limits(db: pog.Connection) -> Result(String, String) {
  use limits <- result.map(usage.limits(db) |> result.map_error(string.inspect))
  [
    "account  period  limit_micro",
    ..list.map(limits, fn(limit) {
      [limit.account, limit.period, int.to_string(limit.limit_micro)]
      |> string.join("  ")
    })
  ]
  |> string.join("\n")
}

pub fn limit_person(
  db: pog.Connection,
  person_id: String,
  limit_micro: Option(Int),
) -> Result(String, String) {
  use names <- result.try(names(db))
  use <- bool.guard(!dict.has_key(names, person_id), Error("no such person"))
  set_limit(db, "person/" <> person_id, limit_micro)
}

pub fn limit_team(
  db: pog.Connection,
  name: String,
  limit_micro: Option(Int),
) -> Result(String, String) {
  let scope = "team/" <> name
  use exists <- result.try(
    rights.scope_exists(rights.postgres(db), scope:)
    |> result.map_error(string.inspect),
  )
  use <- bool.guard(!exists, Error("no such team"))
  set_limit(db, scope, limit_micro)
}

/// Records the real price of a request whose outcome was not known.
pub fn settle(
  db: pog.Connection,
  request_id: String,
  model: String,
  input_tokens: Int,
  output_tokens: Int,
  cost_micro: Int,
) -> Result(String, String) {
  usage.settle(
    usage.by_operator(db),
    request_id:,
    model_actual: model,
    input_tokens:,
    output_tokens:,
    // The operator states the cost, so no part of the input counts as cached.
    cached_input_tokens: 0,
    cache_write_tokens: 0,
    cost_micro:,
  )
  |> result.map(fn(outcome) {
    case outcome {
      usage.Done ->
        request_id
        <> " is settled: charged "
        <> int.to_string(cost_micro)
        <> " microdollars."
      usage.Repeated ->
        request_id <> " is settled already; nothing was charged again."
    }
  })
  |> result.map_error(fn(refusal) {
    case refusal {
      usage.SettledDifferently ->
        "it is settled with other numbers; nothing was charged"
      usage.UnknownRequest -> "no such request"
      usage.NotSent -> "this request was never sent"
      usage.Invalid(_)
      | usage.UnknownBudget
      | usage.BudgetExhausted
      | usage.LimitReached(_)
      | usage.TurnLimitReached
      | usage.TurnRequestsExhausted
      | usage.RequestIdReused
      | usage.AlreadySent
      | usage.AlreadySettled
      | usage.AlreadyReleased
      | usage.TryAgain
      | usage.Failed(_) -> string.inspect(refusal)
    }
  })
}

fn set_limit(
  db: pog.Connection,
  account: String,
  limit_micro: Option(Int),
) -> Result(String, String) {
  usage.set_limit(
    usage.postgres(db),
    account:,
    period: context.period,
    limit_micro:,
  )
  |> result.map(fn(_) {
    case limit_micro {
      Some(limit) ->
        account <> " may spend " <> int.to_string(limit) <> " microdollars."
      None -> account <> " has no limit."
    }
  })
  |> result.map_error(string.inspect)
}

fn spend(
  db: pog.Connection,
  by: usage.SpendBy,
) -> Result(List(usage.Spend), String) {
  usage.spend(db, by) |> result.map_error(string.inspect)
}

/// The names of the people by id.
fn names(db: pog.Connection) -> Result(Dict(String, String), String) {
  people.everybody(people.postgres(db))
  |> result.map(fn(everybody) {
    everybody
    |> list.map(fn(listed) { #(listed.person.id, listed.person.name) })
    |> dict.from_list
  })
  |> result.map_error(string.inspect)
}

/// People choose their names, so a name is quoted: it must not steer a terminal
/// or look like another line.
fn person_line(names: Dict(String, String), row: usage.Spend) -> String {
  case row.key {
    "person/" <> id -> {
      let name = dict.get(names, id) |> result.unwrap("")
      line(id <> "  " <> string.inspect(name), row)
    }
    other -> line(other, row)
  }
}

fn line(key: String, row: usage.Spend) -> String {
  [
    key,
    int.to_string(row.requests),
    int.to_string(row.settled_micro),
    int.to_string(row.unsettled_micro),
  ]
  |> string.join("  ")
}

fn unsettled_line(entry: usage.Unsettled) -> String {
  [
    entry.request_id,
    entry.turn_id,
    entry.route,
    int.to_string(entry.maximum_micro),
    int.to_string(entry.age_seconds),
  ]
  |> string.join("  ")
}
