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

/// Why sealing again stopped, in words for the operator.
pub type Stopped {
  Stopped(reason: String)
}

pub type Operations {
  Operations(
    /// The same vault, which opens what the previous secret has sealed too.
    accepting: fn(Vault, String) -> Result(Vault, vault.VaultError),
    /// Seals every key with the secret of now and words what is left, for the
    /// operator.
    /// The last argument seals a token of the hub's own again.
    reseal: fn(pog.Connection, Vault, fn(String) -> String) ->
      Result(String, Stopped),
  )
}

pub const operations = Operations(accepting: vault.accepting, reseal: run)

fn run(
  database: pog.Connection,
  vault: Vault,
  token: fn(String) -> String,
) -> Result(String, Stopped) {
  reseal(database, vault, token) |> result.map(words)
}

/// Seals every key with the secret of now.
pub fn reseal(
  database: pog.Connection,
  vault: Vault,
  token: fn(String) -> String,
) -> Result(Report, Stopped) {
  handler.handle(postgres.store(database), vault, token)
  |> result.map_error(fn(refusal) {
    Stopped(case refusal {
      handler.NotSealed -> "not encrypted"
      handler.Failed(ports.StoreUnavailable) -> "the database does not answer"
      handler.Failed(ports.StoreDefect(detail:)) -> detail
    })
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
