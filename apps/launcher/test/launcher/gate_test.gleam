//// The gate over real sockets, with a proxy behind it that says what it got.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Pid, type Subject}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import glisten
import launcher/connect_request
import launcher/gate
import launcher/hosts
import launcher/rule
import launcher/ways
import mug
import sandbox

const tunnel = "CONNECT mirror.example.com:443 HTTP/1.1\r\n\r\n"

/// What the proxy behind does with the request of the gate.
type Behind {
  Opens
  OpensAndCloses
  Refuses
  /// Takes the host and does not get there.
  Misses
}

/// What the gate and the proxy behind it told.
type Seen {
  Seen(
    got: Subject(String),
    refused: Subject(#(String, String)),
    passed: Subject(#(String, String)),
    missed: Subject(#(String, String)),
    handlers: Subject(Pid),
    book: hosts.Book,
  )
}

fn behind(does: Behind, got: Subject(String)) -> Int {
  let name = process.new_name("behind")
  let assert Ok(_) =
    glisten.new(fn(_) { #(Nil, None) }, fn(state, message, connection) {
      case message {
        glisten.Packet(bytes) -> {
          let assert Ok(text) = bit_array.to_string(bytes)
          process.send(got, text)
          let send = fn(answer) {
            let answer = bytes_tree.from_string(answer)
            let _ = glisten.send(connection, answer)
            Nil
          }
          case string.starts_with(text, "CONNECT"), does {
            False, Opens
            | False, OpensAndCloses
            | False, Refuses
            | False, Misses
            -> glisten.continue(state)
            True, Opens -> {
              send("HTTP/1.1 200 OK\r\n\r\nhello")
              glisten.continue(state)
            }
            True, OpensAndCloses -> {
              send("HTTP/1.1 200 OK\r\n\r\nhello")
              glisten.stop()
            }
            True, Refuses -> {
              send("HTTP/1.1 407 Denied\r\n\r\nprivate address")
              glisten.stop()
            }
            True, Misses -> {
              send("HTTP/1.1 502 Bad gateway\r\n\r\nno route")
              glisten.stop()
            }
          }
        }
        glisten.User(_) -> glisten.continue(state)
      }
    })
    |> glisten.with_listener_name(name)
    |> glisten.start(0)
  glisten.get_server_info(name, 1000).port
}

fn start(does: Behind, limits: gate.Limits) -> #(Int, Seen) {
  let book = hosts.new()
  let assert Ok(_) = hosts.start(book)
  list_of(book, None)
  let seen =
    Seen(
      got: process.new_subject(),
      refused: process.new_subject(),
      passed: process.new_subject(),
      missed: process.new_subject(),
      handlers: process.new_subject(),
      book:,
    )
  let assert Ok(ceiling) =
    sandbox.hosts("mirror.example.com,mirror.example.com:80")
  let rules =
    rule.Rules(
      caller: fn(address) {
        assert address == "127.0.0.1"
        process.send(seen.handlers, process.self())
        Ok("a-1")
      },
      way: fn(name, host) {
        case hosts.current(book, name) {
          Ok(allowed) -> ways.way(ceiling, allowed, host)
          Error(hosts.NoOperation) -> rule.Closed
        }
      },
      told: fn(outcome, name, what) {
        case outcome {
          rule.Refused -> process.send(seen.refused, #(name, what))
          rule.Passed -> process.send(seen.passed, #(name, what))
          rule.Missed -> process.send(seen.missed, #(name, what))
        }
      },
    )
  let public = gate.Upstream("127.0.0.1", behind(does, seen.got))
  #(listen(rules, gate.Upstreams(public, None), limits, 10), seen)
}

/// The gate takes a port of its caller, so try until one is free.
fn listen(
  rules: rule.Rules,
  upstreams: gate.Upstreams,
  limits: gate.Limits,
  tries: Int,
) -> Int {
  let port = 10_000 + int.random(20_000)
  // A taken port must not end the test with the server that failed.
  process.trap_exits(True)
  case gate.start(rules, upstreams, limits, bind: "127.0.0.1", listen: port) {
    Ok(_) -> port
    Error(_) if tries > 1 -> listen(rules, upstreams, limits, tries - 1)
    Error(_) -> 0
  }
}

fn list_of(book: hosts.Book, allowed: hosts.Allowed) -> Nil {
  let assert Ok(Nil) =
    hosts.with(
      book,
      "a-1",
      allowed,
      busy: Nil,
      give: fn(_) { Ok(Nil) },
      work: fn() { Ok(Nil) },
    )
  Nil
}

fn connect(port: Int, text: String) -> mug.Socket {
  let assert Ok(socket) =
    mug.new("127.0.0.1", port:)
    |> mug.timeout(milliseconds: 2000)
    |> mug.connect
  let assert Ok(Nil) = mug.send(socket, bit_array.from_string(text))
  socket
}

/// What came until the other side closed or said nothing more, and which.
fn read(socket: mug.Socket, seen: String) -> #(String, Bool) {
  case mug.receive(socket, timeout_milliseconds: 500) {
    Ok(bytes) -> {
      let assert Ok(text) = bit_array.to_string(bytes)
      read(socket, seen <> text)
    }
    Error(mug.Timeout) -> #(seen, False)
    Error(_) -> #(seen, True)
  }
}

/// The next refusal that the gate told.
type Heard {
  Told(sandbox: String, what: String)
  Silence
}

fn refusal(seen: Seen) -> Heard {
  case process.receive(seen.refused, 1000) {
    Ok(#(sandbox, what)) -> Told(sandbox, what)
    Error(Nil) -> Silence
  }
}

fn gone(pid: Pid) -> Bool {
  let monitor = process.monitor(pid)
  let down =
    process.new_selector()
    |> process.select_specific_monitor(monitor, fn(_) { Nil })
    |> process.selector_receive(1000)
  down == Ok(Nil)
}

pub fn only_an_allowed_host_gets_through_with_a_request_of_the_gate_test() -> Nil {
  let #(port, seen) = start(Opens, gate.limits)
  let socket =
    connect(
      port,
      "CONNECT Mirror.example.com:443 HTTP/1.1\r\nX-Smokescreen-Role: other\r\n\r\n",
    )
  assert read(socket, "") == #("HTTP/1.1 200 OK\r\n\r\nhello", False)
  let authority = "mirror.example.com:443"
  assert process.receive(seen.got, 1000)
    == Ok(
      "CONNECT "
      <> authority
      <> " HTTP/1.1\r\nHost: "
      <> authority
      <> "\r\n\r\n",
    )
  assert process.receive(seen.refused, 100) == Error(Nil)
  assert process.receive(seen.passed, 1000)
    == Ok(#("a-1", "mirror.example.com"))
}

pub fn only_a_private_host_goes_to_the_proxy_with_private_ranges_test() -> Nil {
  let assert Ok(ceiling) =
    sandbox.hosts(
      "*,*.example.com,private:wiki.example.com,git.example.com:8443",
    )
  let way = ways.way(ceiling, None, _)
  assert way("wiki.example.com") == rule.Private
  assert way("wiki.example.com:443") == rule.Private
  // These may rebind to a private address, and their proxy refuses it.
  assert way("other.example.com") == rule.Public
  assert way("wiki.example.com:80") == rule.Public
  assert way("git.example.com:8443") == rule.Public
  assert way("wiki.example.com:8443") == rule.Closed
  assert ways.way(ceiling, Some(["hex.pm"]), "wiki.example.com") == rule.Closed
}

pub fn a_private_host_has_a_tunnel_through_its_own_proxy_test() -> Nil {
  let public = process.new_subject()
  let private = process.new_subject()
  let rules =
    rule.Rules(
      caller: fn(_) { Ok("a-1") },
      way: fn(_, host) {
        case host {
          "wiki.example.com" -> rule.Private
          _ -> rule.Public
        }
      },
      told: fn(_, _, _) { Nil },
    )
  let upstreams =
    gate.Upstreams(
      gate.Upstream("127.0.0.1", behind(Opens, public)),
      Some(gate.Upstream("127.0.0.1", behind(Opens, private))),
    )
  let port = listen(rules, upstreams, gate.limits, 10)
  let _ = connect(port, "CONNECT wiki.example.com:443 HTTP/1.1\r\n\r\n")
  let assert Ok("CONNECT wiki.example.com:443" <> _) =
    process.receive(private, 1000)
  assert process.receive(public, 100) == Error(Nil)
  let _ = connect(port, tunnel)
  let assert Ok("CONNECT mirror.example.com:443" <> _) =
    process.receive(public, 1000)
  assert process.receive(private, 100) == Error(Nil)
}

pub fn every_refusal_of_the_gate_is_told_with_the_sandbox_test() -> Nil {
  let #(port, seen) = start(Opens, gate.limits)
  use #(request, status, what) <- list.each([
    #(
      "CONNECT other.example.com:443 HTTP/1.1\r\n\r\n",
      "403",
      "other.example.com",
    ),
    #(
      "CONNECT mirror.example.com:22 HTTP/1.1\r\n\r\n",
      "403",
      "mirror.example.com:22",
    ),
    #(
      "GET http://Plain.example.com/a HTTP/1.1\r\n\r\n",
      "403",
      "plain.example.com:80",
    ),
    #("nonsense\r\n\r\n", "403", "invalid-request"),
    #(string.repeat("a", 9000), "431", "head-too-large"),
  ])
  let #(answer, _) = read(connect(port, request), "")
  assert string.starts_with(answer, "HTTP/1.1 " <> status)
  assert refusal(seen) == Told("a-1", what)
  assert process.receive(seen.got, 0) == Error(Nil)
}

pub fn the_client_is_heard_only_after_the_proxy_behind_agreed_test() -> Nil {
  let #(port, seen) = start(Opens, gate.limits)
  let _ = connect(port, tunnel <> "early")
  let assert Ok(first) = process.receive(seen.got, 1000)
  assert string.ends_with(first, "\r\n\r\n")
  assert process.receive(seen.got, 1000) == Ok("early")
}

pub fn a_refusal_of_the_proxy_behind_is_passed_on_and_told_test() -> Nil {
  let #(port, seen) = start(Refuses, gate.limits)
  let answer = read(connect(port, tunnel <> "early"), "")
  assert answer == #("HTTP/1.1 407 Denied\r\n\r\nprivate address", True)
  assert refusal(seen) == Told("a-1", "mirror.example.com")
  let assert Ok(_) = process.receive(seen.got, 1000)
  assert process.receive(seen.got, 100) == Error(Nil)
  assert process.receive(seen.passed, 0) == Error(Nil)
}

/// Nobody refused it, so nobody has to look for a missing rule.
pub fn an_allowed_host_that_is_down_is_not_told_as_refused_test() -> Nil {
  let #(port, seen) = start(Misses, gate.limits)
  let answer = read(connect(port, tunnel), "")
  assert answer == #("HTTP/1.1 502 Bad gateway\r\n\r\nno route", True)
  assert process.receive(seen.missed, 1000)
    == Ok(#("a-1", "mirror.example.com"))
  assert process.receive(seen.refused, 100) == Error(Nil)
  assert process.receive(seen.passed, 0) == Error(Nil)
}

pub fn tunnels_closed_by_the_proxy_behind_leave_no_process_test() -> Nil {
  let #(port, seen) = start(OpensAndCloses, gate.limits)
  use _ <- list.each(list.repeat(Nil, 20))
  let socket = connect(port, tunnel)
  assert read(socket, "") == #("HTTP/1.1 200 OK\r\n\r\nhello", True)
  // The client keeps its side open, so only the gate can end the handler.
  let assert Ok(handler) = process.receive(seen.handlers, 1000)
  assert gone(handler)
}

pub fn a_request_that_never_ends_is_dropped_test() -> Nil {
  let #(port, seen) = start(Opens, gate.Limits(..gate.limits, head_ms: 100))
  let #(answer, closed) = read(connect(port, "CONNECT a"), "")
  assert string.starts_with(answer, "HTTP/1.1 408")
  assert closed
  assert refusal(seen) == Told("a-1", "head-timeout")
}

pub fn a_caller_has_so_many_connections_and_no_more_test() -> Nil {
  let #(port, seen) = start(Opens, gate.Limits(..gate.limits, per_caller: 2))
  let open = fn() {
    let socket = connect(port, tunnel)
    #(socket, read(socket, "").0)
  }
  let #(first, one) = open()
  let #(_, two) = open()
  assert string.starts_with(one, "HTTP/1.1 200")
  assert string.starts_with(two, "HTTP/1.1 200")
  assert string.starts_with(open().1, "HTTP/1.1 429")
  assert refusal(seen) == Told("a-1", "too-many-connections")
  let assert Ok(Nil) = mug.shutdown(first)
  process.sleep(100)
  assert string.starts_with(open().1, "HTTP/1.1 200")
}

pub fn a_host_taken_off_the_list_closes_its_open_tunnel_test() -> Nil {
  let #(port, seen) = start(Opens, gate.limits)
  let socket = connect(port, tunnel)
  let assert #(_, False) = read(socket, "")
  let assert Ok(_) = process.receive(seen.got, 1000)
  let assert Ok(Nil) = mug.send(socket, <<"one":utf8>>)
  assert process.receive(seen.got, 1000) == Ok("one")
  list_of(seen.book, Some([]))
  let assert Ok(Nil) = mug.send(socket, <<"two":utf8>>)
  assert read(socket, "") == #("", True)
  assert process.receive(seen.got, 100) == Error(Nil)
  assert refusal(seen) == Told("a-1", "mirror.example.com")
}

pub fn nothing_but_a_tunnel_is_read_test() -> Nil {
  let asks = fn(text) { connect_request.read(bit_array.from_string(text)) }
  assert asks("CONNECT a.org:443 HTTP/1.1\r\nHost: b.org\r\n\r\nmore")
    == Some(Ok(connect_request.Tunnel("a.org", bit_array.from_string("more"))))
  assert asks("CONNECT a.org:443 HTTP/1.1\r\n") == None
  assert asks("CONNECT A.org:8443 HTTP/1.1\r\n\r\n")
    == Some(Ok(connect_request.Tunnel("a.org:8443", <<>>)))
  assert asks("CONNECT :443 HTTP/1.1\r\n\r\n")
    == Some(Error(connect_request.NotATunnel("invalid-request")))
  assert asks("CONNECT " <> string.repeat("a", 254) <> ":22 HTTP/1.1\r\n\r\n")
    == Some(Error(connect_request.NotATunnel("invalid-request")))
  use port <- list.each(["0", "08443", "+22", "65536", "https", ""])
  assert asks("CONNECT a.org:" <> port <> " HTTP/1.1\r\n\r\n")
    == Some(Error(connect_request.NotATunnel("a.org")))
}

/// Programs ask a proxy for an address without TLS in this way. The host gets
/// the request as if it came straight to it, and closes after one answer: the
/// next request may be for another host, which the gate has to see.
pub fn a_page_without_tls_goes_through_a_tunnel_of_the_gate_test() -> Nil {
  let #(port, seen) = start(Opens, gate.limits)
  let socket =
    connect(
      port,
      "POST http://Mirror.example.com/a?b=1#c HTTP/1.1\r\nHost: other.example.com\r\nProxy-Connection: keep-alive\r\nConnection: keep-alive\r\nProxy-Authorization: Basic x\r\nAccept: */*\r\nContent-Length: 2\r\n\r\nhi",
    )
  // Nothing of the answer of the proxy behind.
  assert read(socket, "") == #("", False)
  assert process.receive(seen.got, 1000)
    == Ok(
      "CONNECT mirror.example.com:80 HTTP/1.1\r\nHost: mirror.example.com:80\r\n\r\n",
    )
  assert process.receive(seen.got, 1000)
    == Ok(
      "POST /a?b=1 HTTP/1.1\r\nHost: mirror.example.com\r\nConnection: close\r\nAccept: */*\r\nContent-Length: 2\r\n\r\nhi",
    )
  assert process.receive(seen.passed, 1000)
    == Ok(#("a-1", "mirror.example.com:80"))
}

pub fn a_page_is_wanted_from_its_host_and_port_test() -> Nil {
  use #(address, host, line) <- list.each([
    #("http://a.org", "a.org:80", "GET / HTTP/1.1\r\nHost: a.org\r\n"),
    #("http://a.org:/", "a.org:80", "GET / HTTP/1.1\r\nHost: a.org\r\n"),
    #("http://a.org?x", "a.org:80", "GET /?x HTTP/1.1\r\nHost: a.org\r\n"),
    #(
      "http://A.org:8080/x",
      "a.org:8080",
      "GET /x HTTP/1.1\r\nHost: a.org:8080\r\n",
    ),
    #("http://a.org#@b.org/", "a.org:80", "GET / HTTP/1.1\r\nHost: a.org\r\n"),
    // Nothing of a password goes on.
    #(
      "http://me:secret@x@a.org:80/x?k=1",
      "a.org:80",
      "GET /x?k=1 HTTP/1.1\r\nHost: a.org\r\n",
    ),
  ])
  let asked = "GET " <> address <> " HTTP/1.1\r\n\r\n"
  let request = bit_array.from_string(line <> "Connection: close\r\n\r\n")
  assert connect_request.read(bit_array.from_string(asked))
    == Some(Ok(connect_request.Page(host, request)))
}

pub fn a_request_for_no_page_is_told_with_its_host_test() -> Nil {
  use #(address, told) <- list.each([
    #("https://a.org/x", "a.org"),
    #("ftp://a.org:21/x", "a.org:21"),
    #("http://", "invalid-request"),
    #("http://:80/", "invalid-request"),
    #("http://a.org:99999/", "invalid-request"),
    #("http://private:a.org:443/", "private:a.org:443"),
    #("/x", "invalid-request"),
  ])
  let asked = "GET " <> address <> " HTTP/1.1\r\n\r\n"
  assert #(address, connect_request.read(bit_array.from_string(asked)))
    == #(address, Some(Error(connect_request.NotATunnel(told))))
}

/// A gate apart asks over the network, so not for every packet.
pub fn an_answer_about_an_open_tunnel_holds_for_a_while_test() -> Nil {
  let limits = gate.Limits(..gate.limits, answer_ms: 400)
  let #(port, seen) = start(Opens, limits)
  let socket = connect(port, tunnel)
  let assert #(_, False) = read(socket, "")
  let assert Ok(_) = process.receive(seen.got, 1000)
  process.sleep(400)
  let assert Ok(Nil) = mug.send(socket, <<"one":utf8>>)
  assert process.receive(seen.got, 1000) == Ok("one")
  list_of(seen.book, Some([]))
  let assert Ok(Nil) = mug.send(socket, <<"two":utf8>>)
  assert process.receive(seen.got, 1000) == Ok("two")
  process.sleep(400)
  let assert Ok(Nil) = mug.send(socket, <<"three":utf8>>)
  assert read(socket, "") == #("", True)
  assert process.receive(seen.got, 100) == Error(Nil)
  assert refusal(seen) == Told("a-1", "mirror.example.com")
}

pub fn a_host_with_control_characters_is_no_tunnel_test() -> Nil {
  use host <- list.each([
    "a.org\nforged",
    "a.org\u{001b}[2J",
    "a.org\rforged",
    "a.org\u{009b}2J",
    "a.org\u{0085}x",
    "a.org\u{2028}x",
  ])
  let asked =
    bit_array.from_string("CONNECT " <> host <> ":443 HTTP/1.1\r\n\r\n")
  assert connect_request.read(asked)
    == Some(Error(connect_request.NotATunnel(connect_request.unreadable)))
}
