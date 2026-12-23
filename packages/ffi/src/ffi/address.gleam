//// The part of the bridge that asks the resolver of Erlang.

import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/erlang/charlist.{type Charlist}
import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// The first IPv4 address of a host, as this computer resolves its name.
pub fn ipv4(host: String) -> Result(String, String) {
  use #(a, b, c, d) <- result.map(
    getaddr(charlist.from_string(host), atom.create("inet"))
    |> result.map_error(string.inspect),
  )
  [a, b, c, d] |> list.map(int.to_string) |> string.join(".")
}

@external(erlang, "inet", "getaddr")
fn getaddr(
  host: Charlist,
  family: Atom,
) -> Result(#(Int, Int, Int, Int), Dynamic)
