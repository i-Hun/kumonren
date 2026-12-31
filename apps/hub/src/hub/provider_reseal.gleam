//// Seals the keys of model providers again while the secret of the vault is
//// changed, as `server reseal` does for keys of servers.

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/browser_reseal
import hub/web_providers
import mcp_hub
import model_providers
import pog
import storage

/// The passwords of websites and then these keys, as one report.
pub fn with_sites(
  database: pog.Connection,
  vault: mcp_hub.Vault,
) -> Result(String, storage.Failure) {
  use sites <- result.try(browser_reseal.run(database, vault))
  use providers <- result.map(run(database, vault))
  sites <> "\n" <> providers
}

/// What the operator reads. A key that neither secret opens stays.
pub fn run(
  database: pog.Connection,
  vault: mcp_hub.Vault,
) -> Result(String, storage.Failure) {
  use all <- result.try(model_providers.all(database))
  use #(sealed, left) <- result.map(
    list.try_fold(all, #(0, []), fn(done, one) {
      let #(sealed, left) = done
      let kept = #(sealed, [one.name, ..left])
      case web_providers.sealed_again(vault, one) {
        Ok(None) -> Ok(done)
        Error(_) -> Ok(kept)
        Ok(Some(again)) -> {
          use replaced <- result.map(model_providers.replace_key(
            database,
            before: one,
            sealed_key: again.sealed_key,
          ))
          case replaced {
            True -> #(sealed + 1, left)
            False -> kept
          }
        }
      }
    }),
  )
  let done =
    "Keys of model providers sealed again: " <> int.to_string(sealed) <> "."
  list.fold(list.reverse(left), done, fn(text, one) {
    text <> "\nLeft, run again or store it again: " <> one
  })
}
