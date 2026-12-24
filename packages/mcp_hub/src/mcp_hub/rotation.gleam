//// What the hub does while the secret that seals stored keys is changed.

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import mcp_hub/ports
import mcp_hub/reseal_keys/handler
import mcp_hub/reseal_keys/postgres
import mcp_hub/vault.{type Vault}
import pog

pub type Report =
  handler.Report

pub type Operations {
  Operations(
    /// The same vault, which opens what the previous secret has sealed too.
    accepting: fn(Vault, String) -> Result(Vault, Nil),
    /// Seals every key with the secret of now and words what is left, for the
    /// operator. The `Error` says why it stopped.
    reseal: fn(pog.Connection, Vault) -> Result(String, String),
  )
}

pub const operations = Operations(accepting: vault.accepting, reseal: run)

fn run(db: pog.Connection, vault: Vault) -> Result(String, String) {
  reseal(db, vault) |> result.map(words)
}

/// Seals every key with the secret of now. The `Error` says why it stopped.
pub fn reseal(db: pog.Connection, vault: Vault) -> Result(Report, String) {
  handler.handle(postgres.store(db), vault)
  |> result.map_error(fn(refusal) {
    case refusal {
      handler.NotSealed -> "not encrypted"
      handler.Failed(ports.StoreUnavailable) -> "the database does not answer"
      handler.Failed(ports.StoreDefect(detail:)) -> detail
    }
  })
}

/// What the operator reads before they remove the previous secret.
fn words(report: Report) -> String {
  let done = "Sealed again: " <> int.to_string(report.resealed) <> ". "
  case report.left {
    [] -> done <> "No key needs the previous secret any more."
    left ->
      done
      <> "Left: "
      <> int.to_string(list.length(left))
      <> ".\n"
      <> string.join(list.map(left, left_line), "\n")
  }
}

fn left_line(left: handler.Left) -> String {
  let key = case left.owner {
    None -> left.server
    Some(person) -> left.server <> " of " <> person
  }
  key
  <> case left.busy {
    True -> ": in use, run again"
    False ->
      ": neither secret opens it: check the previous one, or give the key again"
  }
}
