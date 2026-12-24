//// The key of a server, out of the vault. It goes only to the address that it was
//// given for.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub/ports
import mcp_hub/vault

/// The header and the value, or nothing when the server has no key. A key that
/// may not go to the server as it is now is a defect.
pub fn read(
  keys: ports.Keys,
  server: String,
  url: String,
) -> Result(Option(#(String, String)), ports.StoreError) {
  use sealed <- result.try(keys.find(server))
  case sealed {
    None -> Ok(None)
    Some(sealed) -> {
      let no = fn(why) {
        ports.StoreDefect("the key of server " <> server <> " " <> why)
      }
      use <- bool.guard(sealed.url != url, Error(no("is for another address")))
      vault.open(keys.vault, sealed)
      |> result.map(fn(value) { Some(#(sealed.header, value)) })
      |> result.replace_error(no("does not open"))
    }
  }
}
