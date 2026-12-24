//// The part of the bridge that asks the resolver of Erlang.

import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/erlang/charlist.{type Charlist}
import gleam/int
import gleam/list
import gleam/result
import gleam/string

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
