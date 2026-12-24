//// The proxy of the sandboxes on Kubernetes. It lets through only the hosts
//// that the sandbox of the caller has now, and hands the connection on to
//// Smokescreen, which looks up the name and refuses private addresses. It takes
//// nothing but `CONNECT host:443` and sends Smokescreen a request of its own, so
//// no header of a sandbox gets there.

import exception
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor
import gleam/otp/supervision.{type ChildSpecification}
import gleam/string
import glisten.{type Connection, Packet, User}
import glisten/transport
import mug

/// The proxy behind this one.
pub type Upstream {
  Upstream(host: String, port: Int)
}

/// Whether the sandbox at this address may reach this host now. It writes down
/// what it refuses.
pub type Verdict =
  fn(String, String) -> Bool

type Stage {
  Head(BitArray)
  Open(mug.Socket)
}

/// The request line and its headers. A sandbox sends nothing more before the
/// answer.
const head_limit = 8192

const connect_ms = 10_000

pub fn supervised(
  verdict: Verdict,
  upstream: Upstream,
  bind bind: String,
  listen listen: Int,
) -> ChildSpecification(Nil) {
  supervision.worker(fn() { start(verdict, upstream, bind:, listen:) })
  |> supervision.map_data(fn(_) { Nil })
}

pub fn start(
  verdict: Verdict,
  upstream: Upstream,
  bind bind: String,
  listen listen: Int,
) -> actor.StartResult(static_supervisor.Supervisor) {
  glisten.new(fn(_) { #(Head(<<>>), None) }, fn(stage, message, connection) {
    case message {
      Packet(bytes) -> receive(stage, bytes, connection, verdict, upstream)
      User(_) -> glisten.continue(stage)
    }
  })
  |> glisten.with_close(fn(stage) {
    case stage {
      Open(socket) -> {
        let _ = mug.shutdown(socket)
        Nil
      }
      Head(_) -> Nil
    }
  })
  |> glisten.bind(bind)
  |> glisten.start(listen)
}

fn receive(
  stage: Stage,
  bytes: BitArray,
  connection: Connection(Nil),
  verdict: Verdict,
  upstream: Upstream,
) -> glisten.Next(Stage, glisten.Message(Nil)) {
  case stage {
    Open(socket) ->
      case mug.send(socket, bytes) {
        Ok(Nil) -> glisten.continue(stage)
        Error(_) -> glisten.stop()
      }
    Head(before) -> {
      let head = bit_array.append(before, bytes)
      case request(head) {
        None -> {
          case bit_array.byte_size(head) > head_limit {
            True -> refuse(connection, "431 Request Header Fields Too Large")
            False -> glisten.continue(Head(head))
          }
        }
        Some(Error(Nil)) -> refuse(connection, "403 Forbidden")
        Some(Ok(#(host, rest))) ->
          case verdict(caller(connection), host) {
            False -> refuse(connection, "403 Forbidden")
            True -> open(connection, upstream, host, rest)
          }
      }
    }
  }
}

/// `None` until the headers are all there. `Error` is anything but a tunnel to
/// port 443. The rest is what came after them.
pub fn request(head: BitArray) -> Option(Result(#(String, BitArray), Nil)) {
  case split(head, <<>>) {
    None -> None
    Some(#(line, rest)) -> Some(target(line, rest))
  }
}

fn split(left: BitArray, seen: BitArray) -> Option(#(BitArray, BitArray)) {
  case left {
    <<"\r\n\r\n":utf8, rest:bytes>> -> Some(#(seen, rest))
    <<byte, rest:bytes>> -> split(rest, <<seen:bits, byte>>)
    _ -> None
  }
}

fn target(head: BitArray, rest: BitArray) -> Result(#(String, BitArray), Nil) {
  case bit_array.to_string(head) {
    Error(Nil) -> Error(Nil)
    Ok(text) -> {
      let line = case string.split_once(text, "\r\n") {
        Ok(#(line, _)) -> line
        Error(Nil) -> text
      }
      case string.split(line, " ") {
        ["CONNECT", authority, "HTTP/1." <> _] ->
          case string.split(authority, ":") {
            [host, "443"] if host != "" -> Ok(#(string.lowercase(host), rest))
            _ -> Error(Nil)
          }
        _ -> Error(Nil)
      }
    }
  }
}

fn open(
  connection: Connection(Nil),
  upstream: Upstream,
  host: String,
  rest: BitArray,
) -> glisten.Next(Stage, glisten.Message(Nil)) {
  let authority = host <> ":" <> "443"
  let greeting =
    "CONNECT " <> authority <> " HTTP/1.1\r\nHost: " <> authority <> "\r\n\r\n"
  let options =
    mug.new(upstream.host, port: upstream.port)
    |> mug.timeout(milliseconds: connect_ms)
  case mug.connect(options) {
    Error(_) -> refuse(connection, "502 Bad Gateway")
    Ok(socket) -> {
      case mug.send(socket, <<greeting:utf8, rest:bits>>) {
        Error(_) -> refuse(connection, "502 Bad Gateway")
        Ok(Nil) -> {
          let _ = process.spawn(fn() { back(socket, connection) })
          glisten.continue(Open(socket))
        }
      }
    }
  }
}

/// Copies what the proxy behind answers, also its refusal of the address.
fn back(socket: mug.Socket, connection: Connection(Nil)) -> Nil {
  use <- exception.defer(fn() {
    let _ = transport.close(connection.transport, connection.socket)
    Nil
  })
  copy(socket, connection)
}

fn copy(socket: mug.Socket, connection: Connection(Nil)) -> Nil {
  case mug.receive(socket, timeout_milliseconds: 3_600_000) {
    Ok(bytes) ->
      case glisten.send(connection, bytes_tree.from_bit_array(bytes)) {
        Ok(Nil) -> copy(socket, connection)
        Error(_) -> Nil
      }
    Error(_) -> Nil
  }
}

fn refuse(
  connection: Connection(Nil),
  status: String,
) -> glisten.Next(Stage, glisten.Message(Nil)) {
  let answer =
    "HTTP/1.1 "
    <> status
    <> "\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"
  let _ = glisten.send(connection, bytes_tree.from_string(answer))
  glisten.stop()
}

fn caller(connection: Connection(Nil)) -> String {
  case glisten.get_connection_info(connection) {
    Ok(info) -> glisten.ip_address_to_string(info.ip_address)
    Error(Nil) -> ""
  }
}
