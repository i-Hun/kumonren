//// The part of the bridge that asks the resolver of Erlang.

import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/erlang/charlist.{type Charlist}
import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// Every address of a host, IPv4 first: four numbers each for IPv4 and eight for
/// IPv6. Empty when the name has none.
pub fn all(host: String) -> List(List(Int)) {
  let name = charlist.from_string(host)
  let four =
    getaddrs(name, atom.create("inet"))
    |> result.unwrap([])
    |> list.map(fn(address) {
      let #(a, b, c, d) = address
      [a, b, c, d]
    })
  let six =
    getaddrs6(name, atom.create("inet6"))
    |> result.unwrap([])
    |> list.map(fn(address) {
      let #(a, b, c, d, e, f, g, h) = address
      [a, b, c, d, e, f, g, h]
    })
  list.append(four, six)
}

@external(erlang, "inet", "getaddrs")
fn getaddrs(
  host: Charlist,
  family: Atom,
) -> Result(List(#(Int, Int, Int, Int)), Dynamic)

@external(erlang, "inet", "getaddrs")
fn getaddrs6(
  host: Charlist,
  family: Atom,
) -> Result(List(#(Int, Int, Int, Int, Int, Int, Int, Int)), Dynamic)

/// Why a host has no address; `reason` is the word of `inet`.
pub type Failure {
  NotResolved(host: String, reason: Dynamic)
}

/// The reason alone, without the host.
pub fn failure_to_string(failure: Failure) -> String {
  let NotResolved(host: _, reason:) = failure
  string.inspect(reason)
}

/// The first IPv4 address of a host, as this computer resolves its name.
pub fn ipv4(host: String) -> Result(String, Failure) {
  use #(a, b, c, d) <- result.map(
    getaddr(charlist.from_string(host), atom.create("inet"))
    |> result.map_error(NotResolved(host:, reason: _)),
  )
  [a, b, c, d] |> list.map(int.to_string) |> string.join(".")
}

@external(erlang, "inet", "getaddr")
fn getaddr(
  host: Charlist,
  family: Atom,
) -> Result(#(Int, Int, Int, Int), Dynamic)
