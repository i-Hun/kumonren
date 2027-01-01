//// Seals the keys of model providers and the client secrets of sign-in providers
//// again while the secret of the vault is changed, as `server reseal` does for
//// keys of servers.

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/browser_reseal
import hub/stored_providers
import hub/web_providers
import mcp_hub
import model_providers
import pog
import sign_in_providers
import storage

/// The passwords of websites and then these keys, as one report.
pub fn with_sites(
  database: pog.Connection,
  vault: mcp_hub.Vault,
) -> Result(String, storage.Failure) {
  use sites <- result.try(browser_reseal.run(database, vault))
  use providers <- result.try(run(database, vault))
  use sign_ins <- result.map(run_sign_ins(database, vault))
  sites <> "\n" <> providers <> "\n" <> sign_ins
}

/// The same for the client secrets of sign-in providers.
pub fn run_sign_ins(
  database: pog.Connection,
  vault: mcp_hub.Vault,
) -> Result(String, storage.Failure) {
  use all <- result.try(sign_in_providers.all(database))
  use answers <- result.map(
    list.try_map(all, fn(one) {
      case stored_providers.sealed_again(vault, one) {
        Ok(None) -> Ok(#(one.name, Current))
        Error(_) -> Ok(#(one.name, Left))
        Ok(Some(again)) -> {
          use replaced <- result.map(sign_in_providers.replace_secret(
            database,
            before: one,
            sealed_secret: again.sealed_secret,
          ))
          case replaced {
            True -> #(one.name, Again)
            False -> #(one.name, Left)
          }
        }
      }
    }),
  )
  let names = fn(wanted) {
    list.filter(answers, fn(answer) { answer.1 == wanted })
    |> list.map(fn(answer) { answer.0 })
  }
  report("Secrets of sign-in providers", list.length(names(Again)), names(Left))
}

type Resealed {
  Current
  Again
  Left
}

fn report(what: String, sealed: Int, left: List(String)) -> String {
  let done = what <> " sealed again: " <> int.to_string(sealed) <> "."
  use text, one <- list.fold(left, done)
  text <> "\nLeft, run again or store it again: " <> one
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
  report("Keys of model providers", sealed, list.reverse(left))
}
