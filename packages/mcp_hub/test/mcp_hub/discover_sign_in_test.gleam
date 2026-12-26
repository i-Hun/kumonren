//// Finding the sign-in of a server of which only the address is known.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import mcp_hub/discover_sign_in/handler as discover
import mcp_hub/ports.{type Web}

const server = "https://crm.example/mcp"

const back = "https://hub.example/connections/callback/crm"

const resource =
  "{\"resource\":\"https://crm.example/mcp\",\"authorization_servers\":[\"https://login.example/acme\"],\"scopes_supported\":[\"read\",\"write\"]}"

const provider =
  "{\"issuer\":\"https://login.example/acme\",\"authorization_endpoint\":\"https://login.example/acme/authorize\",\"token_endpoint\":\"https://login.example/acme/token\",\"registration_endpoint\":\"https://login.example/acme/register\",\"code_challenge_methods_supported\":[\"S256\"],\"scopes_supported\":[\"read\",\"offline_access\"]}"

const client =
  "{\"client_id\":\"made-for-us\",\"token_endpoint_auth_method\":\"none\"}"

const resource_at =
  "https://crm.example/.well-known/oauth-protected-resource/mcp"

const provider_at = "https://login.example/.well-known/openid-configuration/acme"

const register_at = "https://login.example/acme/register"

/// Answers what it has for an address, and 404 for any other. The server turns
/// away with `challenge`.
fn web(challenge: String, pages: List(#(String, #(Int, String)))) -> Web {
  fn(url, body: Option(String)) {
    case list.key_find(pages, url), url == server && body != None {
      Ok(#(status, text)), _ -> Ok(#(status, [], <<text:utf8>>))
      Error(Nil), True -> Ok(#(401, [#("www-authenticate", challenge)], <<>>))
      Error(Nil), False -> Ok(#(404, [], <<>>))
    }
  }
}

fn pages() -> List(#(String, #(Int, String))) {
  [
    #(resource_at, #(200, resource)),
    #(provider_at, #(200, provider)),
    #(register_at, #(201, client)),
  ]
}

fn find(web: Web) -> Result(discover.Found, discover.Problem) {
  discover.handle(web, discover.Command(url: server, redirect_uri: back))
}

pub fn the_well_known_addresses_lead_to_a_registered_client_test() -> Nil {
  let assert Ok(found) = find(web("Bearer", pages()))
  assert found.sign_in.authorization_endpoint
    == "https://login.example/acme/authorize"
  assert found.sign_in.token_endpoint == "https://login.example/acme/token"
  assert found.sign_in.client_id == "made-for-us"
  // All that the server lists, and a refresh token where the provider has one.
  assert found.sign_in.scope == "read write offline_access"
  assert found.issuer == "https://login.example/acme"
  assert !found.names_itself
}

pub fn what_the_challenge_names_goes_first_test() -> Nil {
  let named = "https://meta.example/crm"
  let challenge =
    "Bearer error=\"invalid_token\", resource_metadata=\""
    <> named
    <> "\", scope=\"tickets\""
  let assert Ok(found) =
    find(web(challenge, [#(named, #(200, resource)), ..pages()]))
  assert found.sign_in.scope == "tickets offline_access"
  // Nothing at the named address: the well-known ones are not asked.
  assert find(web(challenge, pages())) == Error(discover.NoServerMetadata)
}

pub fn the_registration_asks_for_no_secret_and_names_the_way_back_test() -> Nil {
  let plain = web("Bearer", pages())
  let asked = fn(url, body) {
    case url == register_at, body {
      True, Some(sent) -> {
        assert string.contains(sent, "\"token_endpoint_auth_method\":\"none\"")
        assert string.contains(sent, "\"redirect_uris\":[\"" <> back <> "\"]")
        assert string.contains(sent, "\"refresh_token\"")
        plain(url, body)
      }
      _, _ -> plain(url, body)
    }
  }
  let assert Ok(_) = find(asked)
  Nil
}

pub fn what_does_not_hold_is_refused_test() -> Nil {
  let with = fn(url, status, text) {
    find(web("Bearer", [#(url, #(status, text)), ..pages()]))
  }
  let changed = fn(url, text, old, new) {
    with(url, 200, string.replace(text, old, new))
  }
  assert find(web("Bearer", [])) == Error(discover.NoServerMetadata)
  assert changed(resource_at, resource, "crm.example/mcp", "other.example/mcp")
    == Error(discover.OtherResource)
  assert changed(resource_at, resource, "example/mcp", "example/mc")
    == Error(discover.OtherResource)
  assert changed(resource_at, resource, "https://login", "http://login")
    == Error(discover.UnsafeAddress)
  assert with(provider_at, 404, "") == Error(discover.NoProviderMetadata)
  assert changed(provider_at, provider, "/acme\",\"auth", "/eve\",\"auth")
    == Error(discover.OtherIssuer)
  assert changed(
      provider_at,
      provider,
      "https://login.example/acme/token",
      "http://login.example/acme/token",
    )
    == Error(discover.UnsafeAddress)
  assert changed(
      provider_at,
      provider,
      "https://login.example/acme/register",
      "https://10.0.0.1/register",
    )
    == Error(discover.UnsafeAddress)
  assert changed(provider_at, provider, "S256", "plain")
    == Error(discover.NoPkce)
  assert changed(provider_at, provider, "registration_endpoint", "other")
    == Error(discover.NoRegistration)
  assert with(register_at, 403, "{}")
    == Error(discover.RegistrationRefused(403))
  assert with(register_at, 201, "{}")
    == Error(discover.RegistrationRefused(201))
  assert with(register_at, 201, "{\"client_id\":\"c\",\"client_secret\":\"s\"}")
    == Error(discover.SecretClient)
}

/// A server at the root of its host may name the host alone.
pub fn a_resource_above_the_server_is_it_too_test() -> Nil {
  let above = string.replace(resource, "crm.example/mcp", "crm.example")
  let assert Ok(_) =
    find(web("Bearer", [#(resource_at, #(200, above)), ..pages()]))
  Nil
}

pub fn a_silent_provider_is_told_apart_test() -> Nil {
  let plain = web("Bearer", pages())
  let silent = fn(url, body) {
    case url == register_at {
      True -> Error(ports.ProviderSilent)
      False -> plain(url, body)
    }
  }
  assert find(silent) == Error(discover.Silent)
}
