//// What the hub does while the secret that seals stored keys is changed.

import gleam/result
import mcp_hub/ports
import mcp_hub/reseal_keys/handler
import mcp_hub/reseal_keys/postgres
import mcp_hub/vault.{type Vault}
import pog

pub type Report =
  handler.Report

pub type Left =
  handler.Left

/// The same vault, which opens what the previous secret has sealed too.
pub const accepting = vault.accepting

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
