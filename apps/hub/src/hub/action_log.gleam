//// The command that prints the action log, one line for each entry, and the
//// words that every reader of the log uses for an actor and an outcome.

import audit
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import pog
import storage

/// Lines of one call. The next one starts after the last id it printed.
const page = 1000

/// The entries after this id, the oldest first, under a line with the names of
/// the columns.
pub fn list(
  database: pog.Connection,
  after: Int,
) -> Result(String, storage.Failure) {
  use entries <- result.map(audit.actions(database, after:, limit: page))
  [
    "id  time  actor  on_behalf_of  name  target  outcome  facts",
    ..list.map(entries, line)
  ]
  |> string.join("\n")
}

fn line(entry: audit.RecordedAction) -> String {
  let audit.RecordedAction(id:, action:, created_at:) = entry
  [
    int.to_string(id),
    timestamp.to_rfc3339(created_at, calendar.utc_offset),
    actor(action.actor),
    option.unwrap(action.on_behalf_of, "-"),
    action.name,
    action.target,
    outcome(action.outcome),
    facts(action.facts),
  ]
  |> string.join("  ")
}

/// `name=value` by name. Both are codes, so neither holds a space.
fn facts(facts: Dict(String, audit.Fact)) -> String {
  dict.to_list(facts)
  |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  |> list.map(fn(fact) {
    let value = case fact.1 {
      audit.Number(value) -> int.to_string(value)
      audit.Code(value) -> value
    }
    fact.0 <> "=" <> value
  })
  |> string.join(" ")
}

/// `person/<id>` or what else did it.
pub fn actor(actor: audit.Actor) -> String {
  case actor {
    audit.Person(id) -> "person/" <> id
    audit.Engine -> "engine"
    audit.Installation -> "installation"
    audit.Anonymous -> "anonymous"
  }
}

/// How the action ended, in one word.
pub fn outcome(outcome: audit.Outcome) -> String {
  case outcome {
    audit.Allowed -> "allowed"
    audit.Denied -> "denied"
    audit.Done -> "done"
    audit.Unconfirmed -> "unconfirmed"
  }
}
