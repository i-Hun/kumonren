//// The settings of the gateway to MCP servers (ADR-0006). `hub/config` reads the
//// environment and calls this with its reader.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import hub/company.{type Problem, Invalid, Missing}
import hub/gateway
import mcp_hub
import mcp_hub/rotation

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
    /// Where the provider of a server sends the browser of a person back, before the
    /// name of the server. Without `KUMOREN_PUBLIC_URL` nobody can connect an account.
    callback: Option(String),
  )
}

const callback_path = "/connections/callback/"

type Get =
  fn(String) -> Result(String, Nil)

/// Where the hub answers the gateway.
pub const decision_port = 4443

/// Where the gateway takes calls.
pub const gateway_port = 3000

const secret_name = "KUMOREN_MCP_SECRET"

/// Set only while the secret is being changed: it opens what it has sealed.
const previous_name = "KUMOREN_MCP_SECRET_PREVIOUS"

const url_name = "KUMOREN_MCP_GATEWAY_URL"

const names = [
  "KUMOREN_MCP_CERTIFICATES",
  secret_name,
  "KUMOREN_MCP_GATEWAY_CONFIG",
  "KUMOREN_MCP_HOST",
  url_name,
]

/// Nothing set means no MCP servers. With a part of the settings the hub does
/// not start. An empty value counts as not set, because Compose passes those.
/// `others` are the secrets that this one may not repeat.
pub fn read(
  get: Get,
  others: List(String),
) -> Result(Option(Settings), Problem) {
  let values = list.map(names, fn(name) { get(name) |> result.unwrap("") })
  use <- bool.guard(list.all(values, string.is_empty), Ok(None))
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
  let callback = option.map(public_url, fn(url) { url <> callback_path })
  case values {
    [certificates, secret, gateway_config, host, gateway_url] ->
      case
        vault_of(get, secret, others),
        result.map(uri.parse(gateway_url), fn(url) { url.path }),
        gateway.url(Ok(gateway_url))
      {
        Error(name), _, _ -> Error(Invalid(name))
        Ok(vault), Ok(""), Ok(_) ->
          Ok(
            Some(Settings(
              certificates:,
              vault:,
              gateway_config:,
              host:,
              gateway_url:,
              callback:,
            )),
          )
        Ok(_), _, _ -> Error(Invalid(url_name))
      }
    _ -> Error(Missing(secret_name))
  }
}

/// For a command that needs the keys and no other setting.
pub fn vault(get: Get) -> Result(mcp_hub.Vault, String) {
  let secret = get(secret_name) |> result.unwrap("")
  vault_of(get, secret, [])
  |> result.map_error(fn(name) { name <> " is not set or not valid" })
}

/// The `Error` names the setting that is wrong.
fn vault_of(
  get: Get,
  secret: String,
  others: List(String),
) -> Result(mcp_hub.Vault, String) {
  use <- bool.guard(list.contains(others, secret), Error(secret_name))
  use vault <- result.try(
    mcp_hub.vault(secret) |> result.replace_error(secret_name),
  )
  case get(previous_name) |> result.unwrap("") {
    "" -> Ok(vault)
    // The same secret twice changes nothing and hides a mistake.
    previous if previous == secret -> Error(previous_name)
    previous ->
      rotation.accepting(vault, previous) |> result.replace_error(previous_name)
  }
}
