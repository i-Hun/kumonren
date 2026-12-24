//// The gate over real sockets, with a proxy behind it that says what it got.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/option.{None, Some}
import gleam/string
import glisten
import launcher/gate
import mug

fn behind(got: Subject(String)) -> Int {
  let name = process.new_name("behind")
  let assert Ok(_) =
    glisten.new(fn(_) { #(Nil, None) }, fn(state, message, connection) {
      case message {
        glisten.Packet(bytes) -> {
          let assert Ok(text) = bit_array.to_string(bytes)
          process.send(got, text)
          let answer = bytes_tree.from_string("HTTP/1.1 200 OK\r\n\r\nhello")
          let _ = glisten.send(connection, answer)
          glisten.continue(state)
        }
        glisten.User(_) -> glisten.continue(state)
      }
    })
    |> glisten.with_listener_name(name)
    |> glisten.start(0)
  glisten.get_server_info(name, 1000).port
}

fn send(port: Int, text: String) -> String {
  let assert Ok(socket) =
    mug.new("127.0.0.1", port:)
    |> mug.timeout(milliseconds: 2000)
    |> mug.connect
  let assert Ok(Nil) = mug.send(socket, bit_array.from_string(text))
  read(socket, "")
}

/// Until the other side closes or says nothing more.
fn read(socket: mug.Socket, seen: String) -> String {
  case mug.receive(socket, timeout_milliseconds: 500) {
    Ok(bytes) -> {
      let assert Ok(text) = bit_array.to_string(bytes)
      read(socket, seen <> text)
    }
    Error(_) -> seen
  }
}

fn start(got: Subject(String), asked: Subject(#(String, String))) -> Int {
  let verdict = fn(address, host) {
    process.send(asked, #(address, host))
    host == "mirror.example.com"
  }
  listen(verdict, gate.Upstream("127.0.0.1", behind(got)), 10)
}

/// The gate takes a port of its caller, so try until one is free.
fn listen(verdict: gate.Verdict, upstream: gate.Upstream, tries: Int) -> Int {
  let port = 20_000 + int.random(20_000)
  case gate.start(verdict, upstream, bind: "127.0.0.1", listen: port) {
    Ok(_) -> port
    Error(_) if tries > 1 -> listen(verdict, upstream, tries - 1)
    Error(_) -> 0
  }
}

pub fn only_an_allowed_host_gets_through_with_a_request_of_the_gate_test() -> Nil {
  let got = process.new_subject()
  let asked = process.new_subject()
  let port = start(got, asked)
  let answer =
    send(
      port,
      "CONNECT Mirror.example.com:443 HTTP/1.1\r\nX-Smokescreen-Role: other\r\n\r\n",
    )
  assert string.ends_with(answer, "hello")
  assert process.receive(asked, 1000)
    == Ok(#("127.0.0.1", "mirror.example.com"))
  let authority = "mirror.example.com:443"
  assert process.receive(got, 1000)
    == Ok(
      "CONNECT "
      <> authority
      <> " HTTP/1.1\r\nHost: "
      <> authority
      <> "\r\n\r\n",
    )
}

pub fn a_refused_host_never_reaches_the_proxy_behind_test() -> Nil {
  let got = process.new_subject()
  let asked = process.new_subject()
  let port = start(got, asked)
  let answer = send(port, "CONNECT other.example.com:443 HTTP/1.1\r\n\r\n")
  assert string.starts_with(answer, "HTTP/1.1 403")
  assert process.receive(got, 100) == Error(Nil)
}

pub fn nothing_but_a_tunnel_to_443_is_read_test() -> Nil {
  let asks = fn(text) { gate.request(bit_array.from_string(text)) }
  assert asks("CONNECT a.org:443 HTTP/1.1\r\nHost: b.org\r\n\r\nmore")
    == Some(Ok(#("a.org", bit_array.from_string("more"))))
  assert asks("CONNECT a.org:443 HTTP/1.1\r\n") == None
  assert asks("CONNECT a.org:22 HTTP/1.1\r\n\r\n") == Some(Error(Nil))
  assert asks("GET http://a.org/ HTTP/1.1\r\n\r\n") == Some(Error(Nil))
  assert asks("CONNECT :443 HTTP/1.1\r\n\r\n") == Some(Error(Nil))
}
