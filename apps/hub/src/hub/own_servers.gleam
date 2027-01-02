//// The MCP servers that a person adds for themselves: who may, under which
//// name, and at which address. Only that person's agent sees them.

import gleam/bit_array
import gleam/crypto
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import hub/skill_source

pub const setting_name = "KUMONREN_PERSONAL_TOOL_SERVERS"

/// So many one person may have: each stands in the configuration of the gateway.
pub const limit = 20

/// `open`: everybody may add one, else administrators only. `resolve` gives
/// every address of a name.
pub type Policy {
  Policy(open: Bool, resolve: fn(String) -> List(List(Int)))
}

/// The setting is neither `everybody` nor `administrators`.
pub type BadSetting {
  BadSetting
}

/// Why a person who is no administrator may not use an address.
pub type BadAddress {
  /// The hub sends to it: only TLS proves that the server at the address is
  /// the one that the name stands for.
  NotHttps
  /// A name of the inside of the company, or one that does not resolve.
  NotPublic
}

/// Whether everybody may.
pub fn open(value: Option(String)) -> Result(Bool, BadSetting) {
  case value {
    None | Some("") | Some("everybody") -> Ok(True)
    Some("administrators") -> Ok(False)
    Some(_) -> Error(BadSetting)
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

pub fn check(policy: Policy, url: String) -> Result(Nil, BadAddress) {
  // The catalog reads the address with the same parser, and refuses more.
  use host <- result.try(case uri.parse(url) {
    Ok(uri.Uri(scheme: Some("https"), userinfo: None, host: Some(host), ..)) ->
      Ok(host)
    Ok(_) | Error(Nil) -> Error(NotHttps)
  })
  case skill_source.checked_address(policy.resolve(host)) {
    Ok(_) -> Ok(Nil)
    Error(_) -> Error(NotPublic)
  }
}
