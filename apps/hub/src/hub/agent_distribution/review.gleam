//// Validate and display a plan without publishing its content.

import agent_distribution as ledger
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/agent_distribution/identity
import hub/agent_distribution/manifest.{type Entry, Cron, Mcp, Package, Text}
import hub/agent_distribution/resources
import hub/agent_distribution/schedules
import hub/agent_distribution/servers
import pog

pub type Change {
  Change(entry: Entry, old: Option(ledger.Entry))
}

pub type Refusal {
  Refusal(kind: String, name: String, problem: resources.Refusal)
}

pub fn check(
  database: pog.Connection,
  person: String,
  changes: List(Change),
  now: Int,
  applying: Bool,
) -> Result(Nil, Refusal) {
  let additions =
    list.count(changes, fn(change) {
      case change.entry.content {
        Cron(..) -> option.is_none(change.old)
        Text(_) | Package(..) | Mcp(_) -> False
      }
    })
  use Nil <- result.try(
    schedules.capacity(database, person, additions, applying)
    |> result.map_error(fn(problem) {
      Refusal("schedule", "quota", resources.Schedule(problem))
    }),
  )
  list.try_each(changes, fn(change) {
    let entry = change.entry
    let checked = case change.old {
      Some(old) if old.digest == entry.digest ->
        case entry.content {
          Cron(..) ->
            schedules.kept(database, person, entry.name, old.locator, applying)
            |> result.map_error(resources.Schedule)
          Text(_) | Package(..) | Mcp(_) -> Ok(Nil)
        }
      old ->
        case applying {
          // Changed resources recheck their own invariants when staged.
          True -> Ok(Nil)
          False ->
            resources.check(
              database,
              person,
              entry,
              option.map(old, fn(one) { one.locator }),
              now,
            )
        }
    }
    result.map_error(checked, Refusal(manifest.kind(entry), entry.name, _))
  })
}

pub fn report(
  name: String,
  person: String,
  url: String,
  commit: String,
  reviewed: String,
  revision: Int,
  next: Int,
  changes: List(Change),
  approval: String,
) -> String {
  string.join(
    [
      "distribution: " <> name,
      "person: " <> person,
      "source sha256: " <> identity.digest(<<url:utf8>>),
      "commit: " <> commit,
      "reviewed sha256: " <> reviewed,
      "revision: " <> int.to_string(revision) <> " -> " <> int.to_string(next),
      ..list.append(list.map(changes, describe), ["approval: " <> approval])
    ],
    "\n",
  )
}

fn describe(change: Change) -> String {
  let entry = change.entry
  let verb = case change.old {
    None -> "add"
    Some(old) if old.digest == entry.digest -> "keep"
    Some(_) -> "update"
  }
  let effect = case verb == "keep" {
    True -> ""
    False ->
      case entry.content {
        Cron(..) -> " (will pause; resume separately)"
        Mcp(_) -> " (will be staged off; enable separately)"
        Text(_) | Package(..) -> ""
      }
  }
  let definition = case entry.content {
    Mcp(server) -> " definition sha256: " <> servers.definition_digest(server)
    Text(_) | Package(..) | Cron(..) -> ""
  }
  verb
  <> " "
  <> manifest.kind(entry)
  <> "/"
  <> entry.name
  <> " sha256:"
  <> entry.digest
  <> definition
  <> effect
}
