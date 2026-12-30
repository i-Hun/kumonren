//// Seals the passwords of websites again while the secret of the vault is
//// changed, as `server reseal` does for keys.

import browser
import gleam/int
import gleam/list
import gleam/result
import mcp_hub
import mcp_vault
import pog
import storage

/// What the operator reads. A password that neither secret opens stays.
pub fn run(
  database: pog.Connection,
  vault: mcp_hub.Vault,
) -> Result(String, storage.Failure) {
  use all <- result.try(browser.all(database))
  use #(sealed, left) <- result.map(
    list.try_fold(all, #(0, []), fn(done, one) {
      let #(sealed, left) = done
      let current =
        mcp_vault.site_password_is_current(
          vault,
          one.person,
          one.origin,
          one.sealed,
        )
      case current {
        True -> Ok(done)
        False -> {
          let again =
            mcp_vault.open_site_password(
              vault,
              one.person,
              one.origin,
              one.sealed,
            )
            |> result.try(mcp_vault.seal_site_password(
              vault,
              one.person,
              one.origin,
              _,
            ))
          let kept = #(sealed, [one.origin <> " of " <> one.person, ..left])
          case again {
            Error(_) -> Ok(kept)
            Ok(again) -> {
              use replaced <- result.map(browser.replace(
                database,
                before: one,
                sealed: again,
              ))
              case replaced {
                True -> #(sealed + 1, left)
                False -> kept
              }
            }
          }
        }
      }
    }),
  )
  let done = "Site passwords sealed again: " <> int.to_string(sealed) <> "."
  list.fold(list.reverse(left), done, fn(text, one) {
    text <> "\nLeft, run again or store it again: " <> one
  })
}
