//// One local HTTPS peer with a fresh certificate and no external DNS.

import exception
import ffi/application
import ffi/keyed_get
import ffi/tls_peer.{type Socket}
import gleam/bit_array
import gleam/dynamic.{type Dynamic}
import gleam/erlang/atom
import gleam/erlang/charlist
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}

const timeout_ms = 2000

const token = "synthetic-key+proof=="

pub fn only_the_status_of_a_keyed_get_returns_test() -> Nil {
  let host = charlist.to_string(tls_peer.certificate_name())
  use connected, answer <- with_peer(host, only_status)
  let assert Ok(socket) = connected
  let expected =
    "GET /v1/check HTTP/1.1\r\nHost: "
    <> host
    <> "\r\nUser-Agent: kumonren\r\nAuthorization: Bearer "
    <> token
    <> "\r\nConnection: close\r\n\r\n"
  let assert Ok(received) =
    tls_peer.recv(socket, bit_array.byte_size(<<expected:utf8>>), timeout_ms)
  assert received == <<expected:utf8>>
  // A 206 must not be mistaken for a streamed 200. Don't even wait for the
  // body to finish: the peer reflects the token and holds the connection open.
  assert tls_peer.send(
      socket,
      "HTTP/1.1 206 Partial Content\r\nX-Key: "
        <> token
        <> "\r\nContent-Length: 1000000\r\n\r\n"
        <> token,
    )
    == atom.to_dynamic(atom.create("ok"))
  assert process.receive(answer, within: timeout_ms)
    == Ok(Ok(keyed_get.Reply(206, None)))
}

pub fn a_redirect_after_early_hints_is_reported_not_followed_test() -> Nil {
  use connected, answer <- with_peer(
    charlist.to_string(tls_peer.certificate_name()),
    only_status,
  )
  let assert Ok(socket) = connected
  let assert Ok(_) = tls_peer.recv(socket, 0, timeout_ms)
  let hints = "HTTP/1.1 103 Early Hints\r\nLink: </style.css>\r\n\r\n"
  let redirect = "HTTP/1.1 302 Found\r\nLocation: /elsewhere\r\n\r\n"
  assert tls_peer.send(socket, hints <> redirect)
    == atom.to_dynamic(atom.create("ok"))
  assert process.receive(answer, within: timeout_ms)
    == Ok(Ok(keyed_get.Reply(302, None)))
}

pub fn no_key_is_sent_when_the_certificate_names_a_different_host_test() -> Nil {
  use connected, answer <- with_peer("wrong.example.invalid", only_status)
  let assert Error(_) = connected
  assert process.receive(answer, within: timeout_ms)
    == Ok(Error(keyed_get.NoAnswer))
}

const only_status = keyed_get.Call("GET", None, False)

pub fn a_post_sends_its_body_and_reads_the_whole_answer_test() -> Nil {
  let host = charlist.to_string(tls_peer.certificate_name())
  let call = keyed_get.Call("POST", Some("{\"a\":1}"), True)
  use connected, answer <- with_peer(host, call)
  let assert Ok(socket) = connected
  let expected =
    "POST /v1/check HTTP/1.1\r\nHost: "
    <> host
    <> "\r\nUser-Agent: kumonren\r\nAuthorization: Bearer "
    <> token
    <> "\r\nAccept-Encoding: identity\r\nConnection: close"
    <> "\r\nContent-Type: application/json\r\nContent-Length: 7\r\n\r\n{\"a\":1}"
  let assert Ok(received) =
    tls_peer.recv(socket, bit_array.byte_size(<<expected:utf8>>), timeout_ms)
  assert received == <<expected:utf8>>
  assert tls_peer.send(
      socket,
      "HTTP/1.1 201 Created\r\nTransfer-Encoding: chunked\r\n\r\n"
        <> "4\r\n{\"id\r\n4;x=y\r\n\":7}\r\n0\r\n\r\n",
    )
    == atom.to_dynamic(atom.create("ok"))
  assert process.receive(answer, within: timeout_ms)
    == Ok(Ok(keyed_get.Reply(201, Some(<<"{\"id\":7}":utf8>>))))
}

pub fn a_body_of_a_declared_length_is_whole_or_absent_test() -> Nil {
  let host = charlist.to_string(tls_peer.certificate_name())
  let call = keyed_get.Call("GET", None, True)
  use #(length, body) <- list.each([
    #("2", Some(<<"[]":utf8>>)),
    #("100000", None),
  ])
  use connected, answer <- with_peer(host, call)
  let assert Ok(socket) = connected
  let assert Ok(_) = tls_peer.recv(socket, 0, timeout_ms)
  let response = "HTTP/1.1 200 OK\r\nContent-Length: " <> length <> "\r\n\r\n[]"
  assert tls_peer.send(socket, response) == atom.to_dynamic(atom.create("ok"))
  // The second peer closes before the body is whole.
  case body {
    None -> {
      let _ = tls_peer.close(socket)
      Nil
    }
    Some(_) -> Nil
  }
  assert process.receive(answer, within: timeout_ms)
    == Ok(Ok(keyed_get.Reply(200, body)))
}

fn with_peer(
  host: String,
  call: keyed_get.Call,
  run: fn(
    Result(Socket, Dynamic),
    process.Subject(Result(keyed_get.Reply, keyed_get.Failure)),
  ) -> Nil,
) -> Nil {
  let assert Ok(Nil) = application.start(["ssl"])
  let tag = fn(name) { atom.to_dynamic(atom.create(name)) }
  // Ed25519, rather than OTP's test default of SHA-1.
  let oid =
    dynamic.array([
      dynamic.int(1),
      dynamic.int(3),
      dynamic.int(101),
      dynamic.int(112),
    ])
  let curve = dynamic.array([tag("namedCurve"), oid])
  let options = dynamic.list([dynamic.array([tag("key"), curve])])
  let config =
    tls_peer.certificate(
      dynamic.properties([
        #(tag("root"), options),
        #(tag("peer"), options),
      ]),
    )
  let assert Ok(listener) =
    tls_peer.listen(0, [
      #(
        atom.create("ip"),
        dynamic.array([
          dynamic.int(127),
          dynamic.int(0),
          dynamic.int(0),
          dynamic.int(1),
        ]),
      ),
      #(atom.create("active"), dynamic.bool(False)),
      #(atom.create("mode"), tag("binary")),
      #(atom.create("log_level"), tag("none")),
      ..config
    ])
  use <- exception.defer(fn() { tls_peer.close(listener) })
  let assert Ok(#(_, port)) = tls_peer.sockname(listener)
  let roots = tls_peer.authorities(atom.create("cacerts"), config)
  let answer = process.new_subject()
  process.spawn(fn() {
    keyed_get.request(
      "https://127.0.0.1/v1/check",
      host,
      token,
      call,
      timeout_ms,
      port,
      roots,
    )
    |> process.send(answer, _)
  })
  let assert Ok(client) = tls_peer.accept(listener, timeout_ms)
  use <- exception.defer(fn() { tls_peer.close(client) })
  run(tls_peer.handshake(client, timeout_ms), answer)
}
