//// The providers of sign-in that an administrator keeps in the web UI. They
//// stand beside the one of the environment, share its address for the way back
//// and hold from the next request on, in every hub.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/company.{type Company}
import hub/mcp/settings as mcp_settings
import mcp_hub
import mcp_vault
import people
import pog
import sign_in_providers.{type Stored}
import storage
import wisp

type Get =
  fn(String) -> Option(String)

/// A secret is sealed as that of nobody, bound to the name of the provider.
const sealed_for = "sign-in-provider"

/// Why a provider signs nobody in now.
pub type NotServed {
  /// The secret of the vault is missing, or another one sealed the client
  /// secret.
  KeyClosed
  /// The setting that cannot be used, by its name in the API.
  Unusable(field: String)
}

/// The names in the API and the settings that the hub has checked them by.
const fields = [
  #("issuer", "KUMONREN_OIDC_ISSUER"),
  #("client_id", "KUMONREN_OIDC_CLIENT_ID"),
  #("client_secret", "KUMONREN_OIDC_CLIENT_SECRET"),
  #("scopes", "KUMONREN_OIDC_SCOPES"),
  #("params", "KUMONREN_OIDC_PARAMS"),
  #("required_claim", "KUMONREN_OIDC_REQUIRED_CLAIM"),
]

/// Read like the provider of the environment, whose public address, way back
/// and secret for grants it shares. The first administrator is only named there.
pub fn read(
  get: Get,
  stored: Stored,
  client_secret: String,
) -> Result(Company, NotServed) {
  let value = fn(name) {
    case name {
      "KUMONREN_OIDC_ISSUER" -> Some(stored.issuer)
      "KUMONREN_OIDC_CLIENT_ID" -> Some(stored.client_id)
      "KUMONREN_OIDC_CLIENT_SECRET" -> Some(client_secret)
      "KUMONREN_OIDC_SCOPES" -> Some(stored.scopes)
      "KUMONREN_OIDC_PARAMS" -> Some(stored.params)
      "KUMONREN_OIDC_REQUIRED_CLAIM" -> Some(stored.required_claim)
      "KUMONREN_ADMISSION" ->
        case stored.admits_everybody {
          True -> Some("everybody")
          False -> Some("approval")
        }
      "KUMONREN_FIRST_ADMINISTRATOR" | "KUMONREN_FIRST_ADMINISTRATOR_EMAIL" ->
        None
      _ -> get(name)
    }
  }
  case company.read(value) {
    Ok(Some(company)) -> Ok(company)
    Ok(None) -> Error(Unusable("issuer"))
    Error(company.Missing(name:))
    | Error(company.Invalid(name:))
    | Error(company.Served(name:)) ->
      list.find(fields, fn(field) { field.1 == name })
      |> result.map(fn(field) { field.0 })
      // One of the environment, or equal to the secret for grants.
      |> result.unwrap("client_secret")
      |> Unusable
      |> Error
  }
}

pub fn vault(get: Get) -> Result(mcp_hub.Vault, NotServed) {
  mcp_settings.vault(get) |> result.replace_error(KeyClosed)
}

/// The provider with this client secret.
pub fn seal(
  vault: mcp_hub.Vault,
  stored: Stored,
  client_secret: String,
) -> Result(Stored, NotServed) {
  mcp_vault.seal_site_password(vault, sealed_for, stored.name, client_secret)
  |> result.map(sign_in_providers.with_secret(stored, _))
  |> result.replace_error(KeyClosed)
}

pub fn open(vault: mcp_hub.Vault, stored: Stored) -> Result(String, NotServed) {
  mcp_vault.open_site_password(
    vault,
    sealed_for,
    stored.name,
    stored.sealed_secret,
  )
  |> result.replace_error(KeyClosed)
}

/// The same secret under the vault of now, `None` when it already is.
pub fn sealed_again(
  vault: mcp_hub.Vault,
  stored: Stored,
) -> Result(Option(Stored), NotServed) {
  let current =
    mcp_vault.site_password_is_current(
      vault,
      sealed_for,
      stored.name,
      stored.sealed_secret,
    )
  case current {
    True -> Ok(None)
    False ->
      open(vault, stored)
      |> result.try(seal(vault, stored, _))
      |> result.map(Some)
  }
}

/// The settings of a provider that can be used now.
pub fn opened(get: Get, stored: Stored) -> Result(Company, NotServed) {
  vault(get)
  |> result.try(open(_, stored))
  |> result.try(read(get, stored, _))
}

/// The provider of the environment with all others that are on. One that cannot
/// be used now keeps its sessions and gives no answer.
pub fn beside(
  first: people.Provider,
  database: pog.Connection,
  get: Get,
) -> people.Provider {
  use issuer <- sign_in_providers.with_others(first)
  use stored <- result.map(sign_in_providers.all(database))
  list.find(stored, fn(one) { one.enabled && one.issuer == issuer })
  |> option.from_result
  |> option.map(fn(stored) {
    case opened(get, stored) {
      Ok(company) -> sign_in_providers.provider(company.settings)
      Error(reason) -> {
        let detail = case reason {
          KeyClosed -> "its client secret cannot be opened"
          Unusable(field:) -> "its setting " <> field <> " cannot be used"
        }
        wisp.log_warning("sign-in provider " <> stored.name <> ": " <> detail)
        silent(get, issuer, detail)
      }
    }
  })
}

fn silent(get: Get, issuer: String, detail: String) -> people.Provider {
  let no_answer = Error(people.TryAgain(detail))
  // Without it the grants would look lost and go.
  let grant_secret = get("KUMONREN_GRANT_SECRET") |> option.unwrap("")
  people.custom_provider(
    issuer:,
    fresh_seconds: 300,
    grant_secret:,
    sign_in_url: fn(_) { no_answer },
    grant_url: fn(_, _) { no_answer },
    exchange: fn(_, _) { Error(people.TryAgain(detail)) },
    refresh: fn(_, _) { Error(people.TryAgain(detail)) },
  )
}

/// Those that are on, by the text of their button. The provider of the
/// environment is never one of them, also when a stored one has its issuer.
pub fn enabled(
  database: pog.Connection,
  first: people.Provider,
) -> Result(List(Stored), storage.Failure) {
  use stored <- result.map(sign_in_providers.all(database))
  use one <- list.filter(stored)
  one.enabled && one.issuer != sign_in_providers.issuer(first)
}
