//// A server on a Unix socket, written with `gen_tcp`.

import ffi_local
import gleam/bit_array
import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom
import gleam/erlang/process
import gleam/int
import gleam/option.{Some}
import gleam/string

pub fn nobody_listens_on_the_socket_test() -> Nil {
  assert ask("/tmp/no-such-socket", 100) == Error(ffi_local.NotConnected)
}

pub fn a_body_ends_with_the_connection_test() -> Nil {
  let #(socket, seen) =
    serve(["HTTP/1.1 200 OK\r\nContent-Type: x/y\r\n\r\n", "on", "e"])
  assert ask(socket, 100) == Ok(#(200, <<"one">>))
  let assert Ok(request) = process.receive(seen, 1000)
  assert string.starts_with(request, "POST /v1/things?all=true HTTP/1.1\r\n")
  assert string.ends_with(request, "\r\n\r\n{}")
}

pub fn a_refusal_comes_with_its_status_test() -> Nil {
  let #(socket, _) =
    serve(["HTTP/1.1 404 Not Found\r\nContent-Length: 2\r\n\r\nno"])
  assert ask(socket, 100) == Ok(#(404, <<"no">>))
}

pub fn a_body_over_the_limit_is_no_answer_test() -> Nil {
  let #(socket, _) = serve(["HTTP/1.1 200 OK\r\n\r\n", string.repeat("x", 101)])
  assert ask(socket, 100) == Error(ffi_local.TooLong)
}

fn ask(
  socket: String,
  limit: Int,
) -> Result(#(Int, BitArray), ffi_local.Failure) {
  ffi_local.request(
    socket:,
    method: "post",
    path: "/v1/things?all=true",
    json: Some("{}"),
    timeout_ms: 2000,
    limit:,
  )
}

/// Answers one request with these parts and hands it over.
fn serve(parts: List(String)) -> #(String, process.Subject(String)) {
  let seen = process.new_subject()
  let ready = process.new_subject()
  let path = "build/local-" <> int.to_string(int.random(1_000_000_000))
  process.spawn(fn() {
    let local = dynamic.array([name("local"), dynamic.string(path)])
    let options =
      dynamic.list([
        name("binary"),
        dynamic.array([name("ifaddr"), local]),
        dynamic.array([name("active"), dynamic.bool(False)]),
      ])
    let assert Ok(listener) = listen(0, options)
    process.send(ready, Nil)
    let assert Ok(socket) = accept(listener)
    let assert Ok(request) = receive(socket, 0)
    let assert Ok(text) = bit_array.to_string(request)
    process.send(seen, text)
    send_all(socket, parts)
    close(socket)
  })
  let assert Ok(Nil) = process.receive(ready, 1000)
  #(path, seen)
}

fn send_all(socket: Dynamic, parts: List(String)) -> Nil {
  case parts {
    [] -> Nil
    [part, ..rest] -> {
      let _ = send(socket, <<part:utf8>>)
      process.sleep(20)
      send_all(socket, rest)
    }
  }
}

fn name(text: String) -> Dynamic {
  atom.to_dynamic(atom.create(text))
}

@external(erlang, "gen_tcp", "listen")
fn listen(port: Int, options: Dynamic) -> Result(Dynamic, Dynamic)

@external(erlang, "gen_tcp", "accept")
fn accept(listener: Dynamic) -> Result(Dynamic, Dynamic)

@external(erlang, "gen_tcp", "recv")
fn receive(socket: Dynamic, length: Int) -> Result(BitArray, Dynamic)

@external(erlang, "gen_tcp", "send")
fn send(socket: Dynamic, bytes: BitArray) -> Dynamic

@external(erlang, "gen_tcp", "close")
fn close(socket: Dynamic) -> Dynamic
