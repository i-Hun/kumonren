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

/// A host that notices may go to.
pub opaque type Host {
  Host(name: String, reach: Reach, port: Option(Int))
}

type Reach {
  ItAlone
  /// Every name that ends with a point and this one.
  NamesBelow
}

/// Why a setting is no list of hosts.
pub type HostsError {
  /// Such as an address with a path, or a name with odd characters.
  NotAHost(entry: String)
}

/// Why notices may not go to an address.
pub type Refused {
  /// Not an HTTP address that every reader understands in the same way.
  InvalidUrl
  HostNotListed
}

const url_limit = 2000

const name_characters = "abcdefghijklmnopqrstuvwxyz0123456789-."

/// Hosts between commas, such as `hooks.example.com, *.example.org:8443`. One
/// without a port stands for the usual port of HTTPS or HTTP.
pub fn read(setting: String) -> Result(List(Host), HostsError) {
  string.split(setting, ",")
  |> list.map(string.trim)
  |> list.filter(fn(entry) { entry != "" })
  |> list.try_map(read_host)
}

fn read_host(entry: String) -> Result(Host, HostsError) {
  let #(reach, place) = case entry {
    "*." <> name -> #(NamesBelow, name)
    _ -> #(ItAlone, entry)
  }
  use #(name, port) <- result.try(case string.split(place, ":") {
    [name] -> Ok(#(name, None))
    [name, port] ->
      int.parse(port)
      |> result.map(fn(port) { #(name, Some(port)) })
      |> result.replace_error(NotAHost(entry))
    _ -> Error(NotAHost(entry))
  })
  use <- bool.guard(
    !is_name(name) || string.starts_with(name, "."),
    Error(NotAHost(entry)),
  )
  Ok(Host(name:, reach:, port:))
}

/// Whether notices may go to this address, and its host.
pub fn check(url: String, hosts: List(Host)) -> Result(String, Refused) {
  use <- bool.guard(string.length(url) > url_limit, Error(InvalidUrl))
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
      let host = string.lowercase(host)
      use <- bool.guard(!is_name(host), Error(InvalidUrl))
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

/// Without characters that one reader takes for the end of the host and another
/// one does not.
fn is_name(host: String) -> Bool {
  host != ""
  && string.to_graphemes(host)
  |> list.all(string.contains(name_characters, _))
}
