//// A BEAM-owned executable with four-byte stdin/stdout framing. The child
//// inherits no environment and takes no arguments.

import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/atom
import gleam/erlang/charlist.{type Charlist}
import gleam/erlang/port.{type Port}
import gleam/erlang/process.{type Selector}

pub type Unavailable {
  Unavailable
}

pub type Event {
  Data(BitArray)
  Exited
}

pub fn open(path: String) -> Result(Port, Unavailable) {
  open_worker(charlist.from_string(path))
}

@external(erlang, "Elixir.Ffi.Terminal", "worker")
fn open_worker(path: Charlist) -> Result(Port, Unavailable)

pub fn send(port: Port, data: BitArray) -> Result(Nil, Unavailable) {
  case command(port, data) {
    True -> Ok(Nil)
    False -> Error(Unavailable)
  }
}

pub fn listen(
  selector: Selector(a),
  port: Port,
  map: fn(Event) -> a,
) -> Selector(a) {
  let decoder = {
    use kind <- decode.subfield([1, 0], decode.dynamic)
    use data <- decode.subfield([1, 1], decode.bit_array)
    decode.success(#(kind, data))
  }
  process.select_record(selector, tag: port, fields: 1, mapping: fn(message) {
    case decode.run(message, decoder) {
      Ok(#(kind, data)) ->
        case kind == atom.to_dynamic(atom.create("data")) {
          True -> map(Data(data))
          False -> map(Exited)
        }
      _ -> map(Exited)
    }
  })
}

@external(erlang, "Elixir.Ffi.Terminal", "worker_send")
fn command(port: Port, data: BitArray) -> Bool

pub fn running(port: Port) -> Bool {
  port_info(port) != atom.to_dynamic(atom.create("undefined"))
}

@external(erlang, "erlang", "port_info")
fn port_info(port: Port) -> Dynamic

/// A cancellation flag that is safe to share with an in-flight request.
pub type Gate

pub fn gate() -> Gate {
  atomic_new(1, [])
}

pub fn active(gate: Gate) -> Bool {
  atomic_get(gate, 1) == 0
}

pub fn close(gate: Gate) -> Nil {
  atomic_put(gate, 1, 1)
  Nil
}

@external(erlang, "atomics", "new")
fn atomic_new(size: Int, options: List(Nil)) -> Gate

@external(erlang, "atomics", "get")
fn atomic_get(gate: Gate, index: Int) -> Int

@external(erlang, "atomics", "put")
fn atomic_put(gate: Gate, index: Int, value: Int) -> atom.Atom
