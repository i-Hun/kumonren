//// The MCP servers that a person adds for themselves: under which name, and at
//// which address. Only that person's agent sees them. An administrator adds
//// any, everybody else only one at a host that the operator listed: the
//// certificate of that name is checked on every connection.

import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/uri

pub const setting_name = "KUMONREN_PERSONAL_TOOL_SERVER_HOSTS"

/// So many one person may have: each stands in the configuration of the gateway.
pub const limit = 20

/// The hosts at which who is no administrator may add a server.
pub type Policy {
  Policy(hosts: List(String))
}

/// An entry of the setting is not the name of a host.
pub type BadSetting {
  BadSetting
}

const host_characters = "abcdefghijklmnopqrstuvwxyz0123456789.-"

/// `mcp.example.com,git.corp`. Nothing listed: only administrators add.
pub fn read(value: Option(String)) -> Result(Policy, BadSetting) {
  let hosts =
    option.unwrap(value, "")
    |> string.lowercase
    |> string.split(",")
    |> list.map(string.trim)
    |> list.filter(fn(host) { host != "" })
  let is_host = fn(host) {
    list.all(string.to_graphemes(host), string.contains(host_characters, _))
  }
  case list.all(hosts, is_host) {
    True -> Ok(Policy(hosts))
    False -> Error(BadSetting)
  }
}

/// A name is one for the whole installation, so that of a person's own server
/// ends in a mark of the person: nobody takes a name from the company or from a
/// colleague.
pub fn name(wanted: String, person: String) -> String {
  let mark =
    crypto.hash(crypto.Sha256, <<person:utf8>>)
    |> bit_array.base16_encode
    |> string.lowercase
    |> string.slice(0, 6)
  case string.ends_with(wanted, "-" <> mark) {
    True -> wanted
    False -> wanted <> "-" <> mark
  }
}

/// Whether the address is HTTPS at a listed host. Only TLS proves that the
/// server that answers is the one that the name stands for. The catalog reads an
/// address with the same parser.
pub fn listed(policy: Policy, url: String) -> Bool {
  case uri.parse(url) {
    Ok(uri.Uri(scheme: Some("https"), userinfo: None, host: Some(host), ..)) ->
      list.contains(policy.hosts, string.lowercase(host))
    Ok(_) | Error(Nil) -> False
  }
}

/// The address in the published text of a server.
pub fn address(text: Option(String)) -> Option(String) {
  option.then(text, fn(text) {
    json.parse(text, decode.at(["url"], decode.string))
    |> option.from_result
  })
}
