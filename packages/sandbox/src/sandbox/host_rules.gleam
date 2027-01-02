//// Rules of the hosts that sandboxes may reach: how one is written, what it
//// stands for and what two lists share. Pure.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

const name_characters = "abcdefghijklmnopqrstuvwxyz0123456789-"

/// A host that sandboxes may reach, on one port. A name that begins with `*.`
/// stands for every name with one label in that place, and `*` alone for every
/// name on the two ports of the web. A private one may have a private address.
/// Only `hosts` can build one.
pub opaque type Host {
  Host(name: String, port: Int, private: Bool)
}

/// The port of a host that names none.
const https = 443

/// Every name, on the ports of `https` and `http`.
const everywhere = "*"

const http = 80

/// Why a name is no host of the list.
pub type InvalidHost {
  /// A name without a dot belongs to no host of the internet.
  NoDomain(host: String)
  HostTooLong(host: String)
  InvalidLabel(host: String)
  /// What follows the colon is no port.
  InvalidPort(host: String)
  /// A wildcard needs two labels after it, so that it never spans a top level.
  WideWildcard(host: String)
  /// Only the operator says that a host is private, and only by its whole name.
  PrivateNotHere(host: String)
  /// An address, not a name.
  Address(host: String)
}

/// Reads the list of the operator, with commas between the hosts: `name`,
/// `name:port`, `*.name` for one label in front of a name, `*` for every name on
/// ports 443 and 80, and `private:` before a whole name that may have a private
/// address. No address.
pub fn hosts(text: String) -> Result(List(Host), InvalidHost) {
  use all <- result.map(
    string.split(text, ",")
    |> list.map(string.trim)
    |> list.filter(fn(name) { name != "" })
    |> list.unique
    |> list.try_map(host),
  )
  once(all)
}

/// Every name and port once. One that is there both ways is the private one.
fn once(all: List(Host)) -> List(Host) {
  use one <- list.filter(list.unique(all))
  one.private || !list.contains(all, Host(..one, private: True))
}

/// The same for the list of anybody else, who makes no host private.
pub fn names(text: String) -> Result(List(String), InvalidHost) {
  use all <- result.try(hosts(text))
  list.try_map(all, fn(host) {
    case host.private {
      True -> Error(PrivateNotHere(host.name))
      False -> Ok(host_name(host))
    }
  })
}

fn host(text: String) -> Result(Host, InvalidHost) {
  use <- bool.guard(text == everywhere, Ok(Host(everywhere, https, False)))
  let #(private, written) = case text {
    "private:" <> written -> #(True, written)
    _ -> #(False, text)
  }
  use #(name, port) <- result.try(case string.split(written, ":") {
    [name] -> Ok(#(name, https))
    [name, port] ->
      case int.parse(port) {
        // `+80` and `080` are no second way to write a port.
        Ok(number) if number > 0 && number < 65_536 ->
          case int.to_string(number) == port {
            True -> Ok(#(name, number))
            False -> Error(InvalidPort(text))
          }
        Ok(_) | Error(Nil) -> Error(InvalidPort(text))
      }
    _ -> Error(InvalidLabel(text))
  })
  let #(wildcard, base) = case name {
    "*." <> base -> #(True, base)
    _ -> #(False, name)
  }
  let labels = string.split(base, ".")
  let label_fits = fn(label) {
    let length = string.length(label)
    let characters = string.to_graphemes(label)
    length > 0
    && length < 64
    && list.all(characters, string.contains(name_characters, _))
    && !string.starts_with(label, "-")
    && !string.ends_with(label, "-")
  }
  // An address may also be written as `0x7f.1`. No domain ends like that.
  let is_address = case list.last(labels) {
    Ok("0x" <> digits) ->
      digits == "" || result.is_ok(int.base_parse(digits, 16))
    Ok(label) -> result.is_ok(int.parse(label))
    Error(Nil) -> False
  }
  let short = case wildcard {
    True -> WideWildcard(text)
    False -> NoDomain(text)
  }
  use <- bool.guard(list.length(labels) < 2, Error(short))
  use <- bool.guard(string.length(name) > 253, Error(HostTooLong(text)))
  use <- bool.guard(!list.all(labels, label_fits), Error(InvalidLabel(text)))
  use <- bool.guard(is_address, Error(Address(text)))
  use <- bool.guard(private && wildcard, Error(PrivateNotHere(text)))
  Ok(Host(name, port, private))
}

/// The checked text: the name, and the port unless it is 443.
pub fn host_name(host: Host) -> String {
  case host.port == https {
    True -> host.name
    False -> host.name <> ":" <> int.to_string(host.port)
  }
}

/// The name without the port.
pub fn bare_name(host: Host) -> String {
  host.name
}

pub fn port(host: Host) -> Int {
  host.port
}

pub fn is_private(host: Host) -> Bool {
  host.private
}

/// Whether everything that `target` stands for is within `rule`.
fn covers(rule: Host, target: Host) -> Bool {
  let web = target.port == https || target.port == http
  rule.name == everywhere
  && web
  || rule.port == target.port
  && {
    rule.name == target.name
    || case rule.name, string.split_once(target.name, ".") {
      "*." <> base, Ok(#(label, rest)) -> label != "*" && rest == base
      _, _ -> False
    }
  }
}

/// What two lists of rules both allow. A wildcard stands for one label or for
/// every name, so two rules either share nothing or one is within the other.
fn shared(one: List(Host), other: List(Host)) -> List(Host) {
  let within = fn(these, those) {
    list.filter(these, fn(host) { list.any(those, covers(_, host)) })
  }
  list.append(within(one, other), within(other, one)) |> list.unique
}

fn read(names: List(String)) -> List(Host) {
  list.filter_map(names, host)
}

/// The hosts that one operation asks for. `None` is all that the operator
/// allows.
pub type Allowed =
  Option(List(String))

/// What two lists both allow, so it is never more than either of them.
pub fn both(one: Allowed, other: Allowed) -> Allowed {
  case one, other {
    None, any | any, None -> any
    Some(names), Some(others) ->
      Some(shared(read(names), read(others)) |> list.map(host_name))
  }
}

/// Those of the operator that the operation asks for, and never another one.
pub fn narrow(ceiling: List(Host), allowed: Allowed) -> List(Host) {
  case allowed {
    None -> ceiling
    // What a list names within a rule keeps what the operator says of the rule.
    Some(names) ->
      list.flat_map(ceiling, fn(rule) {
        use asked <- list.filter_map(read(names))
        case covers(asked, rule), covers(rule, asked) {
          True, _ -> Ok(rule)
          False, True -> Ok(Host(..asked, private: rule.private))
          False, False -> Error(Nil)
        }
      })
      |> once
  }
}

/// Whether the operator names exactly this host, as `name` or `name:port`, as
/// private. A wildcard that it also fits changes nothing.
pub fn may_be_private(ceiling: List(Host), target: String) -> Bool {
  case host(target) {
    Ok(target) -> list.contains(ceiling, Host(..target, private: True))
    Error(_) -> False
  }
}

/// Whether the list names this host, as `name` or `name:port`, and the
/// operator allows it. A wildcard is no host to reach.
pub fn may_reach(
  ceiling: List(Host),
  allowed: Allowed,
  target: String,
) -> Bool {
  case host(target) {
    Ok(target) ->
      !string.starts_with(target.name, everywhere)
      && list.any(narrow(ceiling, allowed), covers(_, target))
    Error(_) -> False
  }
}
