//// The command that prints the action log, one line for each entry.

import audit
import gleam/int
import gleam/list
import gleam/option
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import pog

/// Lines of one call. The next one starts after the last id it printed.
const page = 1000

pub fn list(db: pog.Connection, after: Int) -> Result(String, String) {
  use entries <- result.map(
    audit.actions(db, after:, limit: page)
    |> result.map_error(string.inspect),
  )
  [
    "id  time  actor  on_behalf_of  name  target  outcome",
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
  ]
  |> string.join("  ")
}

fn actor(actor: audit.Actor) -> String {
  case actor {
    audit.Person(id) -> "person/" <> id
    audit.Engine -> "engine"
    audit.Installation -> "installation"
    audit.Anonymous -> "anonymous"
  }
}

fn outcome(outcome: audit.Outcome) -> String {
  case outcome {
    audit.Allowed -> "allowed"
    audit.Denied -> "denied"
    audit.Done -> "done"
    audit.Unconfirmed -> "unconfirmed"
  }
}
