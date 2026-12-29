//// OTP bindings for a local TLS peer in the transport tests.

import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom.{type Atom}
import gleam/erlang/charlist.{type Charlist}

pub type Socket

@external(erlang, "net_adm", "localhost")
pub fn certificate_name() -> Charlist

@external(erlang, "public_key", "pkix_test_data")
pub fn certificate(config: Dynamic) -> List(#(Atom, Dynamic))

@external(erlang, "proplists", "get_value")
pub fn authorities(key: Atom, config: List(#(Atom, Dynamic))) -> List(Dynamic)

@external(erlang, "ssl", "listen")
pub fn listen(
  port: Int,
  options: List(#(Atom, Dynamic)),
) -> Result(Socket, Dynamic)

@external(erlang, "ssl", "sockname")
pub fn sockname(socket: Socket) -> Result(#(Dynamic, Int), Dynamic)

@external(erlang, "ssl", "transport_accept")
pub fn accept(socket: Socket, timeout_ms: Int) -> Result(Socket, Dynamic)

@external(erlang, "ssl", "handshake")
pub fn handshake(socket: Socket, timeout_ms: Int) -> Result(Socket, Dynamic)

@external(erlang, "ssl", "recv")
pub fn recv(
  socket: Socket,
  count: Int,
  timeout_ms: Int,
) -> Result(BitArray, Dynamic)

@external(erlang, "ssl", "send")
pub fn send(socket: Socket, data: String) -> Dynamic

@external(erlang, "ssl", "close")
pub fn close(socket: Socket) -> Dynamic
