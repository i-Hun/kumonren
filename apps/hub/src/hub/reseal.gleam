//// Seals again, while the secret of the vault is changed, what it has sealed
//// beside the keys of MCP servers. What is sealed anywhere else has to be one of
//// `kinds`: `server reseal` tells the operator when the previous secret may go.

import browser
import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import hub/setup_vault
import hub/stored_providers
import hub/web_providers
import installation
import mcp_hub
import mcp_vault
import model_providers
import pog
import sign_in_providers
import storage

type Sealed {
  Sealed(
    /// For the operator.
    name: String,
    /// To whom and what the value is bound.
    owner: String,
    about: String,
    bytes: BitArray,
    /// `False` when it changed meanwhile.
    replace: fn(BitArray) -> Result(Bool, storage.Failure),
  )
}

/// What the operator reads, a line for each kind. What neither secret opens
/// stays as it is.
pub fn run(
  database: pog.Connection,
  vault: mcp_hub.Vault,
) -> Result(String, storage.Failure) {
  use kinds <- result.try(kinds(database))
  list.try_map(kinds, fn(kind) {
    let #(what, all) = kind
    let old =
      list.filter(all, fn(one) {
        !mcp_vault.site_password_is_current(
          vault,
          one.owner,
          one.about,
          one.bytes,
        )
      })
    use left <- result.map(left(vault, old, []))
    let sealed = list.length(old) - list.length(left)
    let done = what <> " sealed again: " <> int.to_string(sealed) <> "."
    use text, one <- list.fold(left, done)
    text <> "\nLeft, run again or store it again: " <> one
  })
  |> result.map(string.join(_, "\n"))
}

fn kinds(
  database: pog.Connection,
) -> Result(List(#(String, List(Sealed))), storage.Failure) {
  use passwords <- result.try(browser.all(database))
  use providers <- result.try(model_providers.all(database))
  use sign_ins <- result.try(sign_in_providers.all(database))
  use settings <- result.map(installation.sealed(database))
  [
    #(
      "Site passwords",
      list.map(passwords, fn(one) {
        Sealed(
          name: one.origin <> " of " <> one.person,
          owner: one.person,
          about: one.origin,
          bytes: one.sealed,
          replace: browser.replace(database, before: one, sealed: _),
        )
      }),
    ),
    #(
      "Keys of model providers",
      list.filter(providers, fn(one) { one.sealed_key != <<>> })
        |> list.map(fn(one) {
          Sealed(
            name: one.name,
            owner: web_providers.sealed_for,
            about: one.name,
            bytes: one.sealed_key,
            replace: model_providers.replace_key(
              database,
              before: one,
              sealed_key: _,
            ),
          )
        }),
    ),
    #(
      "Secrets of sign-in providers",
      list.map(sign_ins, fn(one) {
        Sealed(
          name: one.name,
          owner: stored_providers.sealed_for,
          about: one.name,
          bytes: one.sealed_secret,
          replace: sign_in_providers.replace_secret(
            database,
            before: one,
            sealed_secret: _,
          ),
        )
      }),
    ),
    #(
      "Settings of the installation",
      list.map(settings, fn(one) {
        let #(name, value) = one
        Sealed(
          name:,
          owner: setup_vault.sealed_for,
          about: name,
          // One that is no base64 opens with no secret either.
          bytes: bit_array.base64_decode(value) |> result.unwrap(<<>>),
          replace: fn(again) {
            installation.replace_sealed(
              database,
              name,
              value,
              bit_array.base64_encode(again, True),
            )
          },
        )
      }),
    ),
  ]
}

/// The names of those that are not sealed with the secret of now afterwards.
fn left(
  vault: mcp_hub.Vault,
  old: List(Sealed),
  names: List(String),
) -> Result(List(String), storage.Failure) {
  case old {
    [] -> Ok(list.reverse(names))
    [one, ..rest] -> {
      let again =
        mcp_vault.open_site_password(vault, one.owner, one.about, one.bytes)
        |> result.try(mcp_vault.seal_site_password(
          vault,
          one.owner,
          one.about,
          _,
        ))
      use replaced <- result.try(case again {
        Ok(bytes) -> one.replace(bytes)
        Error(_) -> Ok(False)
      })
      use <- bool.lazy_guard(replaced, fn() { left(vault, rest, names) })
      left(vault, rest, [one.name, ..names])
    }
  }
}
