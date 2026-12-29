//// Seals the secret settings of a personal installation with the vault of the
//// keys of MCP servers, under `KUMONREN_MCP_SECRET`.

import gleam/bit_array
import gleam/option.{type Option}
import gleam/result
import hub/mcp/settings as mcp_settings
import installation
import mcp_hub

/// The secret is missing or wrong.
pub type NoVault {
  NoVault
}

/// A sealed value is bound to the name of its setting.
const sealed_for = "installation-setting"

pub fn seals(
  get: fn(String) -> Option(String),
) -> Result(installation.Seals, NoVault) {
  use vault <- result.map(
    mcp_settings.vault(get) |> result.replace_error(NoVault),
  )
  let operations = mcp_hub.site_passwords
  installation.seals(
    seal: fn(name, value) {
      operations.seal(vault, sealed_for, name, value)
      |> result.map(bit_array.base64_encode(_, True))
      |> result.replace_error(installation.unsealable)
    },
    open: fn(name, value) {
      bit_array.base64_decode(value)
      |> result.replace_error(installation.unsealable)
      |> result.try(fn(bytes) {
        operations.open(vault, sealed_for, name, bytes)
        |> result.replace_error(installation.unsealable)
      })
    },
  )
}
