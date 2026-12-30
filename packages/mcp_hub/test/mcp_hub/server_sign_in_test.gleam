//// The sign-in of an administrator at a server that is not in the catalog yet:
//// what the browser keeps and what it brings back.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/uri
import mcp_hub
import mcp_hub/catalog_support
import mcp_hub/ports
import mcp_hub/server_sign_in
import mcp_server_sign_in

const server = "https://crm.example/mcp"

const callback = "https://hub.example/connections/callback/"

/// A provider that names itself in each way back.
fn keys() -> mcp_hub.Keys {
  let answer = fn(status, text) { Ok(#(status, [], <<text:utf8>>)) }
  let web = fn(url, _) {
    case url {
      "https://crm.example/.well-known/oauth-protected-resource/mcp" ->
        answer(
          200,
          "{\"resource\":\"https://crm.example/mcp\",\"authorization_servers\":[\"https://login.example\"]}",
        )
      "https://login.example/.well-known/oauth-authorization-server" ->
        answer(
          200,
          "{\"issuer\":\"https://login.example\",\"authorization_endpoint\":\"https://login.example/authorize\",\"token_endpoint\":\"https://login.example/token\",\"registration_endpoint\":\"https://login.example/register\",\"code_challenge_methods_supported\":[\"S256\"],\"authorization_response_iss_parameter_supported\":true}",
        )
      "https://login.example/register" ->
        answer(201, "{\"client_id\":\"made-for-us\"}")
      _ -> answer(404, "")
    }
  }
  let ask = fn(url, fields) {
    assert url == "https://login.example/token"
    assert list.key_find(fields, "code") == Ok("the-code")
    assert list.key_find(fields, "redirect_uri") == Ok(callback <> "crm")
    assert list.key_find(fields, "resource") == Ok(server)
    let assert Ok(_) = list.key_find(fields, "code_verifier")
    Ok("{\"access_token\":\"at-1\",\"token_type\":\"Bearer\"}")
  }
  ports.Keys(..catalog_support.keys(server), web:, ask:)
}

pub fn the_way_there_and_back_test() -> Nil {
  let keys = keys()
  let assert Ok(begun) =
    mcp_server_sign_in.begin(keys, "crm", server, "ada", callback <> "crm")
  let assert Ok(#("https://login.example/authorize", query)) =
    string.split_once(begun.address, "?")
  let assert Ok(fields) = uri.parse_query(query)
  let assert Ok(state) = list.key_find(fields, "state")
  assert list.key_find(fields, "client_id") == Ok("made-for-us")
  let back = fn(name, person, state, iss) {
    mcp_server_sign_in.returned(begun.keep, name, person, state, iss)
  }
  let issuer = Some("https://login.example")
  assert back("crm", "ada", state, issuer) == Some(server_sign_in.Way(False))
  // Somebody else's, another server's or another attempt's is not ours.
  assert back("crm", "bob", state, issuer) == None
  assert back("mail", "ada", state, issuer) == None
  assert back("crm", "ada", "x", issuer) == None
  // Another provider, and one that leaves its name out though it said not.
  assert back("crm", "ada", state, Some("https://eve.example"))
    == Some(server_sign_in.Way(True))
  assert back("crm", "ada", state, None) == Some(server_sign_in.Way(True))

  let assert Ok(read) =
    mcp_server_sign_in.finish(keys, begun.keep, "ada", callback, "the-code")
  assert read.server == "crm"
  assert read.url == server
  assert read.header == #("authorization", "Bearer at-1")
  assert json.to_string(read.key)
    == "{\"authorization_endpoint\":\"https://login.example/authorize\",\"token_endpoint\":\"https://login.example/token\",\"client_id\":\"made-for-us\",\"scope\":\"\"}"
  assert mcp_server_sign_in.finish(
      keys,
      begun.keep,
      "bob",
      callback,
      "the-code",
    )
    == Error(server_sign_in.Failure("the sign-in is over"))
}
