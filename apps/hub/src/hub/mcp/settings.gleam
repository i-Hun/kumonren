//// The settings of the gateway to MCP servers. `hub/config` reads the
//// environment and calls this with its reader.

import ffi
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/uri
import hub/company.{type Problem, Invalid, Missing}
import hub/gateway
import hub/local_address
import mcp_calls
import mcp_hub
import mcp_vault
import secret_store
import simplifile

/// What the hub and the gateway have to agree on.
pub type Settings {
  Settings(
    /// A directory with `ca.crt`, `tls.crt` and `tls.key`. The gateway sees its
    /// own pair under the same path. `ca.crt` signs certificates for these two
    /// and for nobody else.
    certificates: String,
    /// Opens the keys of the servers.
    vault: mcp_hub.Vault,
    /// The configuration of the gateway, a file that the hub writes.
    gateway_config: String,
    /// The name of the hub for the gateway, and in the certificate of the hub.
    host: String,
    /// Where the hub reaches the gateway, without a path.
    gateway_url: String,
    /// Where the provider sends the browser back, before the server name.
    /// Uses `KUMONREN_PUBLIC_URL` first, or `KUMONREN_LOCAL_URL` on a single
    /// machine. Without either URL there is no callback.
    callback: Option(String),
    /// Who may sign the certificate of a server or of its provider, beside the
    /// authorities of the system.
    authorities: ffi.Authorities,
    /// Whether a tool that opens addresses refuses one that nobody has shown.
    refuse_new_addresses: Bool,
  )
}

/// After the selected public or local URL, before the server name.
pub const callback_path = "/connections/callback/"

type Get =
  fn(String) -> Option(String)

/// Why the keys of servers cannot be opened. The value is not told.
pub type SecretError {
  /// The setting with this name is not set, or its value is too short.
  NoGoodSecret(name: String)
  SameSecret(name: String)
  /// The setting of the secret store that is wrong or missing.
  BadStore(name: String)
}

/// Where the hub answers the gateway.
pub const decision_port = 4443

/// Where the gateway takes calls.
pub const gateway_port = 3000

const refuse_name = "KUMONREN_REFUSE_NEW_ADDRESSES"

/// Not set means off. Another word is an error, never off.
pub fn refuses_new_addresses(get: Get) -> Result(Bool, Problem) {
  case get(refuse_name) {
    None | Some("") | Some("false") -> Ok(False)
    Some("true") -> Ok(True)
    Some(_) -> Error(Invalid(refuse_name))
  }
}

pub fn gateway(settings: Settings, timeout_ms: Int) -> mcp_calls.Gateway {
  mcp_calls.gateway(url: settings.gateway_url <> "/mcp", timeout_ms:)
}

pub const secret_name = "KUMONREN_MCP_SECRET"

/// Set only while the secret is being changed: it opens what it has sealed.
pub const previous_name = "KUMONREN_MCP_SECRET_PREVIOUS"

const url_name = "KUMONREN_MCP_GATEWAY_URL"

/// A PEM file with the authorities of the company for its servers. Only calls of
/// servers and sign-ins at their providers trust them.
pub const authorities_name = "KUMONREN_MCP_AUTHORITIES"

const names = [
  "KUMONREN_MCP_CERTIFICATES",
  secret_name,
  "KUMONREN_MCP_GATEWAY_CONFIG",
  "KUMONREN_MCP_HOST",
  url_name,
]

/// The secret without the servers, if there is one.
fn alone(get: Get, others: List(String)) -> Result(Option(Settings), Problem) {
  case get(secret_name) |> option.unwrap("") {
    "" -> Ok(None)
    secret ->
      vault_of(get, secret, others)
      |> result.map_error(unsealed)
      |> result.replace(None)
  }
}

/// Nothing set, or only the secret, which also seals the keys of model
/// providers, means no MCP servers. With a part of the rest the hub does not
/// start. An empty value counts as not set, because Compose passes those.
/// `others` are the secrets that this one may not repeat.
pub fn read(
  get: Get,
  others: List(String),
) -> Result(Option(Settings), Problem) {
  let values = list.map(names, fn(name) { get(name) |> option.unwrap("") })
  let off =
    list.zip(names, values)
    |> list.all(fn(setting) { setting.0 == secret_name || setting.1 == "" })
  use refuse_new_addresses <- result.try(refuses_new_addresses(get))
  use <- bool.lazy_guard(off, fn() { alone(get, others) })
  use _ <- result.try(
    list.zip(names, values)
    |> list.try_each(fn(setting) {
      case setting {
        #(name, "") -> Error(Missing(name))
        _ -> Ok(Nil)
      }
    }),
  )
  use public_url <- result.try(company.public_url(get))
  use local_url <- result.try(
    local_address.read(get)
    |> result.replace_error(Invalid(local_address.name)),
  )
  use authorities <- result.try(authorities(get))
  let callback =
    option.map(option.or(public_url, local_url), fn(url) {
      url <> callback_path
    })
  case values {
    [certificates, secret, gateway_config, host, gateway_url] ->
      case
        vault_of(get, secret, others),
        result.map(uri.parse(gateway_url), fn(url) { url.path }),
        gateway.url(Some(gateway_url))
      {
        Error(refusal), _, _ -> Error(unsealed(refusal))
        Ok(vault), Ok(""), Ok(_) ->
          Ok(
            Some(Settings(
              certificates:,
              vault:,
              gateway_config:,
              host:,
              gateway_url:,
              callback:,
              authorities:,
              refuse_new_addresses:,
            )),
          )
        Ok(_), _, _ -> Error(Invalid(url_name))
      }
    _ -> Error(Missing(secret_name))
  }
}

/// The file is read once. One that is missing, or has something that is no
/// readable certificate, is an error: a server would only seem to be away.
pub fn authorities(get: Get) -> Result(ffi.Authorities, Problem) {
  case get(authorities_name) |> option.unwrap("") {
    "" -> Ok(ffi.trust.system)
    path ->
      simplifile.read_bits(path)
      |> result.replace_error(Invalid(authorities_name))
      |> result.try(fn(pem) {
        ffi.trust.from_pem(pem)
        |> result.replace_error(Invalid(authorities_name))
      })
  }
}

/// For a command that needs the keys and no other setting.
pub fn vault(get: Get) -> Result(mcp_hub.Vault, SecretError) {
  let secret = get(secret_name) |> option.unwrap("")
  vault_of(get, secret, [])
  |> result.map_error(fn(refusal) {
    case refusal {
      Repeated | TooShort -> NoGoodSecret(secret_name)
      PreviousTooShort -> NoGoodSecret(previous_name)
      SamePrevious | RepeatedPrevious -> SameSecret(previous_name)
      Store(name) -> BadStore(name)
    }
  })
}

/// For the terminal or the log.
pub fn secret_error_to_string(error: SecretError) -> String {
  case error {
    NoGoodSecret(name:) -> name <> " is not set or too short"
    SameSecret(name:) -> name <> " is the same as " <> secret_name
    BadStore(name:) -> name <> " is missing or wrong"
  }
}

fn unsealed(refusal: VaultRefusal) -> Problem {
  case refusal {
    Repeated | TooShort -> Invalid(secret_name)
    SamePrevious | RepeatedPrevious | PreviousTooShort -> Invalid(previous_name)
    Store(name) -> Invalid(name)
  }
}

/// Why a secret opens no vault.
type VaultRefusal {
  /// It is one of the other secrets of the hub.
  Repeated
  TooShort
  PreviousTooShort
  SamePrevious
  /// The previous secret is one of the other secrets of the hub.
  RepeatedPrevious
  /// This setting of the secret store is wrong or missing.
  Store(name: String)
}

/// The `Error` names the setting that is wrong.
fn vault_of(
  get: Get,
  secret: String,
  others: List(String),
) -> Result(mcp_hub.Vault, VaultRefusal) {
  sealing_vault(get, secret, others) |> result.try(with_secret_store(get, _))
}

/// The same vault, which reads the secret store too when it is set up.
fn with_secret_store(
  get: Get,
  vault: mcp_hub.Vault,
) -> Result(mcp_hub.Vault, VaultRefusal) {
  case secret_store.from_settings(get) {
    Ok(None) -> Ok(vault)
    Ok(Some(store)) -> Ok(mcp_vault.with_secret_store(vault, store))
    Error(secret_store.WrongSetting(name:)) -> Error(Store(name))
  }
}

fn sealing_vault(
  get: Get,
  secret: String,
  others: List(String),
) -> Result(mcp_hub.Vault, VaultRefusal) {
  use <- bool.guard(list.contains(others, secret), Error(Repeated))
  use vault <- result.try(
    mcp_hub.vault(secret) |> result.replace_error(TooShort),
  )
  case get(previous_name) |> option.unwrap("") {
    "" -> Ok(vault)
    // The same secret twice changes nothing and hides a mistake.
    previous if previous == secret -> Error(SamePrevious)
    previous -> {
      use <- bool.guard(
        list.contains(others, previous),
        Error(RepeatedPrevious),
      )
      mcp_vault.accept_previous_secret(vault, previous)
      |> result.replace_error(PreviousTooShort)
    }
  }
}
