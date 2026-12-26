//// Slice: finds how a person signs in for a server of which only the address is
//// known, and registers Kumonren there (ADR-0108). As MCP asks: the server names
//// its provider (RFC 9728), the provider names its addresses (RFC 8414 or OpenID
//// Connect Discovery) and takes a new client (RFC 7591). Every address that
//// another one names is checked before the hub goes there.

import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import mcp_hub/catalog.{type Address, type SignIn}
import mcp_hub/discover_sign_in/documents
import mcp_hub/ports.{type Web}

pub type Command {
  /// `redirect_uri` is where the provider may send a browser back.
  Command(url: String, redirect_uri: String)
}

pub type Found {
  Found(
    sign_in: SignIn,
    issuer: String,
    /// Whether the provider names itself in each way back (RFC 9207).
    names_itself: Bool,
  )
}

pub type Problem {
  /// The server describes no provider.
  NoServerMetadata
  /// What the server describes is another one.
  OtherResource
  NoProviderMetadata
  /// The metadata speaks of another provider than the server named.
  OtherIssuer
  /// An address without HTTPS, or one that the gateway would not read as it
  /// stands.
  UnsafeAddress
  NoPkce
  /// The provider takes no new client by itself.
  NoRegistration
  RegistrationRefused(status: Int)
  /// It gives only a client with a secret.
  SecretClient
  Silent
}

/// For whoever adds the server.
pub fn problem_to_string(problem: Problem) -> String {
  case problem {
    NoServerMetadata -> "the server describes no sign-in"
    OtherResource -> "the server describes the sign-in of another address"
    NoProviderMetadata -> "its provider describes no addresses"
    OtherIssuer -> "its provider calls itself by another name"
    UnsafeAddress -> "its provider has an address that is not plain HTTPS"
    NoPkce -> "its provider does not say that it takes PKCE with S256"
    NoRegistration ->
      "its provider registers no client: create one there and enter it"
    RegistrationRefused(status:) ->
      "its provider refused to register a client: status "
      <> int.to_string(status)
    SecretClient ->
      "its provider gives only a client with a secret: create one there and enter it"
    Silent -> "its provider did not answer"
  }
}

/// Longer than any sensible one: they go into a cookie and the published text.
const client_id_limit = 1000

const scope_limit = 1000

pub fn handle(web: Web, command: Command) -> Result(Found, Problem) {
  let Command(url:, redirect_uri:) = command
  let challenge = challenge(web, url)
  use resource <- result.try(resource(web, url, challenge))
  use issuer <- result.try(
    list.first(resource.providers) |> result.replace_error(NoServerMetadata),
  )
  use provider <- result.try(provider(web, issuer))
  use <- bool.guard(!list.contains(provider.challenges, "S256"), Error(NoPkce))
  use <- bool.guard(
    !encrypted(provider.authorization_endpoint)
      || !encrypted(provider.token_endpoint),
    Error(UnsafeAddress),
  )
  use registration <- result.try(option.to_result(
    provider.registration_endpoint,
    NoRegistration,
  ))
  use <- bool.guard(!encrypted(registration), Error(UnsafeAddress))
  let scope = scope(challenge, resource, provider)
  use client_id <- result.map(register(web, registration, redirect_uri, scope))
  Found(
    sign_in: catalog.SignIn(
      authorization_endpoint: provider.authorization_endpoint,
      token_endpoint: provider.token_endpoint,
      client_id:,
      scope:,
      at_sign_in: True,
    ),
    issuer: provider.issuer,
    names_itself: provider.names_itself,
  )
}

/// The parameters of the `Bearer` challenge with which the server turns away a
/// call without a key, if it sends one.
fn challenge(web: Web, url: String) -> List(#(String, String)) {
  let greeting =
    json.object([
      #("jsonrpc", json.string("2.0")),
      #("id", json.int(1)),
      #("method", json.string("initialize")),
      #(
        "params",
        json.object([
          #("protocolVersion", json.string("2025-11-25")),
          #("capabilities", json.object([])),
          #(
            "clientInfo",
            json.object([
              #("name", json.string("kumonren")),
              #("version", json.string("1")),
            ]),
          ),
        ]),
      ),
    ])
  case web(url, Some(json.to_string(greeting))) {
    Ok(#(401, headers, _)) ->
      list.key_filter(headers, "www-authenticate")
      |> list.find_map(fn(value) {
        case string.split_once(string.trim(value), " ") {
          Ok(#(kind, rest)) ->
            case string.lowercase(kind) {
              "bearer" -> Ok(documents.parameters(rest))
              _ -> Error(Nil)
            }
          Error(Nil) -> Error(Nil)
        }
      })
      |> result.unwrap([])
    Ok(_) | Error(_) -> []
  }
}

/// The metadata of the server: at the address that its challenge names, else at
/// the well-known ones.
fn resource(
  web: Web,
  url: String,
  challenge: List(#(String, String)),
) -> Result(documents.Resource, Problem) {
  let server = catalog.address(url)
  let addresses = case list.key_find(challenge, "resource_metadata") {
    Ok(named) -> [named]
    Error(Nil) -> {
      let well_known = origin(server) <> "/.well-known/oauth-protected-resource"
      case without_slash(server.path) {
        "" -> [well_known]
        path -> [well_known <> path, well_known]
      }
    }
  }
  // Plain HTTP only where the server itself is.
  let safe = fn(address) {
    encrypted(address) || same_origin(catalog.address(address), server)
  }
  use <- bool.guard(!list.all(addresses, safe), Error(UnsafeAddress))
  use found <- result.try(
    list.find_map(addresses, read(web, _, documents.resource()))
    |> result.replace_error(NoServerMetadata),
  )
  let described = catalog.address(found.resource)
  let within =
    same_origin(described, server)
    && string.starts_with(
      without_slash(server.path) <> "/",
      without_slash(described.path) <> "/",
    )
  case within {
    True -> Ok(found)
    False -> Error(OtherResource)
  }
}

fn provider(web: Web, issuer: String) -> Result(documents.Provider, Problem) {
  use <- bool.guard(!encrypted(issuer), Error(UnsafeAddress))
  let address = catalog.address(issuer)
  let start = origin(address) <> "/.well-known/"
  let addresses = case without_slash(address.path) {
    "" -> [
      start <> "oauth-authorization-server",
      start <> "openid-configuration",
    ]
    path -> [
      start <> "oauth-authorization-server" <> path,
      start <> "openid-configuration" <> path,
      origin(address) <> path <> "/.well-known/openid-configuration",
    ]
  }
  use found <- result.try(
    list.find_map(addresses, read(web, _, documents.provider()))
    |> result.replace_error(NoProviderMetadata),
  )
  case found.issuer == issuer {
    True -> Ok(found)
    False -> Error(OtherIssuer)
  }
}

/// Nothing of use at this address.
type Missing {
  Missing
}

fn read(
  web: Web,
  url: String,
  decoder: Decoder(value),
) -> Result(value, Missing) {
  case web(url, None) {
    Ok(#(200, _, body)) ->
      json.parse_bits(body, decoder) |> result.replace_error(Missing)
    Ok(_) | Error(_) -> Error(Missing)
  }
}

/// What the server asks for, else all that it lists. `offline_access` brings a
/// refresh token from a provider that offers it.
fn scope(
  challenge: List(#(String, String)),
  resource: documents.Resource,
  provider: documents.Provider,
) -> String {
  let asked = case list.key_find(challenge, "scope") {
    Ok(scope) -> string.split(scope, " ")
    Error(Nil) -> resource.scopes
  }
  let asked = list.filter(asked, fn(word) { word != "" })
  let offline = "offline_access"
  let asked = case
    list.contains(provider.scopes, offline) && !list.contains(asked, offline)
  {
    True -> list.append(asked, [offline])
    False -> asked
  }
  let scope = string.join(asked, " ")
  case string.length(scope) <= scope_limit {
    True -> scope
    False -> ""
  }
}

fn register(
  web: Web,
  endpoint: String,
  redirect_uri: String,
  scope: String,
) -> Result(String, Problem) {
  let local = catalog.address(redirect_uri).host == "localhost"
  let fields = [
    #("client_name", json.string("Kumonren")),
    #("redirect_uris", json.array([redirect_uri], json.string)),
    #(
      "grant_types",
      json.array(["authorization_code", "refresh_token"], json.string),
    ),
    #("response_types", json.array(["code"], json.string)),
    // No secret to keep: PKCE guards the code.
    #("token_endpoint_auth_method", json.string("none")),
    #(
      "application_type",
      json.string(case local {
        True -> "native"
        False -> "web"
      }),
    ),
  ]
  let fields = case scope {
    "" -> fields
    _ -> [#("scope", json.string(scope)), ..fields]
  }
  case web(endpoint, Some(json.to_string(json.object(fields)))) {
    Error(_) -> Error(Silent)
    Ok(#(status, _, body)) if status == 200 || status == 201 -> {
      use #(client_id, method, secret) <- result.try(
        json.parse_bits(body, documents.client())
        |> result.replace_error(RegistrationRefused(status)),
      )
      case method, secret {
        Some("none"), _ | None, None ->
          case client_id != "" && string.length(client_id) <= client_id_limit {
            True -> Ok(client_id)
            False -> Error(RegistrationRefused(status))
          }
        _, _ -> Error(SecretClient)
      }
    }
    Ok(#(status, _, _)) -> Error(RegistrationRefused(status))
  }
}

fn encrypted(url: String) -> Bool {
  catalog.address(url).transport == catalog.Encrypted
}

fn same_origin(one: Address, other: Address) -> Bool {
  one.host != ""
  && one.host == other.host
  && one.port == other.port
  && one.transport == other.transport
}

fn origin(address: Address) -> String {
  let #(scheme, usual) = case address.transport {
    catalog.Encrypted -> #("https://", 443)
    catalog.Plain -> #("http://", 80)
  }
  // A provider may name itself after the `Host` header, which has no usual port.
  case address.port == usual {
    True -> scheme <> address.host
    False -> scheme <> address.host <> ":" <> int.to_string(address.port)
  }
}

fn without_slash(path: String) -> String {
  case string.ends_with(path, "/") {
    True -> without_slash(string.drop_end(path, 1))
    False -> path
  }
}
