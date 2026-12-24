//// Where notices may go. The operator lists the hosts, because the hub stands
//// inside the network of the company: an address that anybody may choose would
//// let them send requests to whatever the hub reaches. Pure.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri.{Uri}

pub opaque type Host {
  Host(name: String, reach: Reach, port: Option(Int))
}

type Reach {
  ItAlone
  /// Every name that ends with a point and this one.
  NamesBelow
}

pub type Refused {
  /// Not an HTTP address that every reader understands in the same way.
  InvalidUrl
  HostNotListed
}

const url_limit = 2000

const name_characters = "abcdefghijklmnopqrstuvwxyz0123456789-."

/// Hosts between commas, such as `hooks.example.com, *.example.org:8443`. One
/// without a port stands for the usual port of HTTPS or HTTP.
pub fn read(setting: String) -> Result(List(Host), Nil) {
  string.split(setting, ",")
  |> list.map(string.trim)
  |> list.filter(fn(entry) { entry != "" })
  |> list.try_map(read_host)
}

fn read_host(entry: String) -> Result(Host, Nil) {
  let #(reach, entry) = case entry {
    "*." <> name -> #(NamesBelow, name)
    _ -> #(ItAlone, entry)
  }
  use #(name, port) <- result.try(case string.split(entry, ":") {
    [name] -> Ok(#(name, None))
    [name, port] ->
      int.parse(port) |> result.map(fn(port) { #(name, Some(port)) })
    _ -> Error(Nil)
  })
  let known =
    string.to_graphemes(name)
    |> list.all(string.contains(name_characters, _))
  use <- bool.guard(
    !known || name == "" || string.starts_with(name, "."),
    Error(Nil),
  )
  Ok(Host(name:, reach:, port:))
}

/// Whether notices may go to this address, and its host.
pub fn check(url: String, hosts: List(Host)) -> Result(String, Refused) {
  use <- bool.guard(!is_plain(url), Error(InvalidUrl))
  case uri.parse(url) {
    Ok(Uri(
      scheme: Some(scheme),
      userinfo: None,
      host: Some(host),
      port:,
      fragment: None,
      ..,
    )) -> {
      use usual <- result.try(case scheme {
        "https" -> Ok(443)
        "http" -> Ok(80)
        _ -> Error(InvalidUrl)
      })
      use <- bool.guard(host == "", Error(InvalidUrl))
      let host = string.lowercase(host)
      let port = option.unwrap(port, usual)
      case list.any(hosts, covers(_, host, port, usual)) {
        True -> Ok(host)
        False -> Error(HostNotListed)
      }
    }
    Ok(_) | Error(Nil) -> Error(InvalidUrl)
  }
}

fn covers(listed: Host, host: String, port: Int, usual: Int) -> Bool {
  let named = case listed.reach {
    ItAlone -> host == listed.name
    NamesBelow -> string.ends_with(host, "." <> listed.name)
  }
  named && port == option.unwrap(listed.port, usual)
}

/// Visible ASCII without the characters that one reader takes for the end of the
/// host and another one does not.
fn is_plain(url: String) -> Bool {
  let length = string.length(url)
  length <= url_limit
  && !string.contains(url, "\\")
  && !string.contains(url, "@")
  && list.all(string.to_utf_codepoints(url), fn(point) {
    let code = string.utf_codepoint_to_int(point)
    code > 0x20 && code < 0x7F
  })
}
