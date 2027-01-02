//// The proxy of the sandboxes. It lets through only the hosts that the sandbox
//// of the caller has now, and hands the connection on to Smokescreen, which looks
//// up the name and refuses private addresses. Only the hosts that the operator
//// calls private go to a Smokescreen that lets some of those through. The gate
//// takes `CONNECT host:port`, or a request for an `http://` address, which it
//// sends through a tunnel of its own. Smokescreen gets a `CONNECT` of the gate in
//// both cases, so no header of a sandbox gets there. It relays nothing of a
//// caller before Smokescreen agreed, and closes a tunnel once its host leaves the
//// list. Every refusal is told with the sandbox, every tunnel that was opened,
//// and every allowed host that was not reached.
////
//// On Kubernetes it is a part of the launcher. On Docker it runs apart, without
//// the rights of the launcher, and asks it over `launcher/gate_rules`.

import exception
import ffi
import gleam/bit_array
import gleam/bool
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import glisten.{type Connection, Packet, User}
import glisten/transport
import launcher/behind
import launcher/connect_request
import launcher/rule.{type Rules}
import launcher/slots.{type Slots}
import mug

/// The proxy behind this one.
pub type Upstream {
  Upstream(host: String, port: Int)
}

/// The proxies behind. Without one for private hosts these go to the public one,
/// which refuses their addresses.
pub type Upstreams {
  Upstreams(public: Upstream, private: Option(Upstream))
}

/// How long a request may take to arrive, how many connections one caller may
/// have open, and for how long an answer about an open tunnel holds.
pub type Limits {
  Limits(head_ms: Int, per_caller: Int, answer_ms: Int)
}

/// For rules in the same process, which are asked about every packet.
pub const limits = Limits(head_ms: 10_000, per_caller: 64, answer_ms: 0)

type Stage {
  Head(BitArray)
  Tunnel(mug.Socket, Pass)
}

/// What an open tunnel is for, and when its rules were asked last.
type Pass {
  Pass(sandbox: String, host: String, asked_at: Int)
}

type State {
  State(stage: Stage, signals: Subject(Signal), over: Bool)
}

type Signal {
  HeadDeadline
  UpstreamClosed
}

type Next =
  glisten.Next(State, glisten.Message(Signal))

/// The request line and its headers.
const head_limit = 8192

/// How long a connection over the cap may stay. Not zero: the server has to hand
/// the socket to its process first.
const over_ms = 1000

pub fn supervised(
  rules: Rules,
  upstreams: Upstreams,
  limits: Limits,
  bind bind: String,
  listen listen: Int,
) -> ChildSpecification(Nil) {
  supervision.supervisor(fn() {
    start(rules, upstreams, limits, bind:, listen:)
  })
  |> supervision.map_data(fn(_) { Nil })
}

pub fn start(
  rules: Rules,
  upstreams: Upstreams,
  limits: Limits,
  bind bind: String,
  listen listen: Int,
) -> actor.StartResult(supervisor.Supervisor) {
  let slots = process.new_name("gate_slots")
  let server =
    glisten.new(
      fn(connection) { open_connection(connection, slots, limits) },
      fn(state: State, message, connection) {
        case message {
          Packet(bytes) ->
            receive(state, bytes, connection, rules, upstreams, limits)
          User(signal) -> signalled(state, signal, connection, rules)
        }
      },
    )
    |> glisten.with_close(shut)
    |> glisten.bind(bind)
  supervisor.new(supervisor.OneForOne)
  |> supervisor.add(slots.supervised(slots, limits.per_caller))
  |> supervisor.add(glisten.supervised(server, listen))
  |> supervisor.start
}

fn open_connection(
  connection: Connection(Signal),
  slots: Slots,
  limits: Limits,
) -> #(State, Option(process.Selector(Signal))) {
  let signals = process.new_subject()
  let over = !slots.take(slots, caller(connection))
  let wait = case over {
    True -> over_ms
    False -> limits.head_ms
  }
  process.send_after(signals, wait, HeadDeadline)
  let selector = process.new_selector() |> process.select(signals)
  #(State(Head(<<>>), signals, over), Some(selector))
}

fn shut(state: State) -> Nil {
  case state.stage {
    Tunnel(socket, _) -> {
      let _ = mug.shutdown(socket)
      Nil
    }
    Head(_) -> Nil
  }
}

fn signalled(
  state: State,
  signal: Signal,
  connection: Connection(Signal),
  rules: Rules,
) -> Next {
  case signal, state.stage {
    HeadDeadline, Head(_) ->
      case state.over {
        True -> too_many(connection, rules)
        False ->
          turn_away(connection, rules, "head-timeout", "408 Request Timeout")
      }
    HeadDeadline, Tunnel(..) -> glisten.continue(state)
    UpstreamClosed, Head(_) | UpstreamClosed, Tunnel(..) -> {
      shut(state)
      let _ = transport.close(connection.transport, connection.socket)
      glisten.stop()
    }
  }
}

fn receive(
  state: State,
  bytes: BitArray,
  connection: Connection(Signal),
  rules: Rules,
  upstreams: Upstreams,
  limits: Limits,
) -> Next {
  case state.stage, state.over {
    Tunnel(socket, pass), _ ->
      case relay(socket, pass, bytes, rules, limits) {
        Ok(pass) ->
          glisten.continue(State(..state, stage: Tunnel(socket, pass)))
        Error(NotRelayed) -> {
          shut(state)
          glisten.stop()
        }
      }
    Head(_), True -> too_many(connection, rules)
    Head(before), False -> {
      let head = bit_array.append(before, bytes)
      case connect_request.read(head) {
        None ->
          case bit_array.byte_size(head) > head_limit {
            True ->
              turn_away(
                connection,
                rules,
                "head-too-large",
                "431 Request Header Fields Too Large",
              )
            False -> glisten.continue(State(..state, stage: Head(head)))
          }
        Some(Error(connect_request.NotATunnel(told:))) ->
          turn_away(connection, rules, told, "403 Forbidden")
        Some(Ok(wanted)) ->
          case rules.caller(caller(connection)) {
            Error(rule.UnknownCaller) -> refuse(connection, "403 Forbidden")
            Ok(sandbox) -> {
              let go = fn(upstream) {
                let pass = Pass(sandbox, wanted.host, ffi.monotonic_ms())
                open(state, connection, rules, upstream, pass, wanted, limits)
              }
              case rules.way(sandbox, wanted.host), upstreams.private {
                rule.Closed, _ -> {
                  rules.told(rule.Refused, sandbox, wanted.host)
                  refuse(connection, "403 Forbidden")
                }
                rule.Private, Some(private) -> go(private)
                rule.Private, None | rule.Public, _ -> go(upstreams.public)
              }
            }
          }
      }
    }
  }
}

type NotRelayed {
  NotRelayed
}

/// Sends bytes of the caller on, unless the host has left the list meanwhile.
fn relay(
  socket: mug.Socket,
  pass: Pass,
  bytes: BitArray,
  rules: Rules,
  limits: Limits,
) -> Result(Pass, NotRelayed) {
  let now = ffi.monotonic_ms()
  let send = fn(pass) {
    mug.send(socket, bytes)
    |> result.replace(pass)
    |> result.replace_error(NotRelayed)
  }
  use <- bool.lazy_guard(now - pass.asked_at < limits.answer_ms, fn() {
    send(pass)
  })
  case rules.way(pass.sandbox, pass.host) {
    rule.Public | rule.Private -> send(Pass(..pass, asked_at: now))
    rule.Closed -> {
      rules.told(rule.Refused, pass.sandbox, pass.host)
      Error(NotRelayed)
    }
  }
}

fn too_many(connection: Connection(Signal), rules: Rules) -> Next {
  turn_away(connection, rules, "too-many-connections", "429 Too Many Requests")
}

/// Refuses a request before its host was looked at, and tells whose it was.
fn turn_away(
  connection: Connection(Signal),
  rules: Rules,
  what: String,
  status: String,
) -> Next {
  case rules.caller(caller(connection)) {
    Ok(sandbox) -> rules.told(rule.Refused, sandbox, what)
    Error(rule.UnknownCaller) -> Nil
  }
  refuse(connection, status)
}

fn open(
  state: State,
  connection: Connection(Signal),
  rules: Rules,
  upstream: Upstream,
  pass: Pass,
  wanted: connect_request.Wanted,
  limits: Limits,
) -> Next {
  let Upstream(host: proxy, port:) = upstream
  let told = rules.told(_, pass.sandbox, pass.host)
  case behind.greet(proxy, port, pass.host) {
    Error(behind.NoTunnel) -> {
      told(rule.Missed)
      refuse(connection, "502 Bad Gateway")
    }
    Ok(#(socket, behind.Agreed(answer))) -> {
      told(rule.Passed)
      let tunnel = State(..state, stage: Tunnel(socket, pass))
      // Who wants a page gets the answer of its host alone.
      let #(answer, first) = case wanted {
        connect_request.Tunnel(first:, ..) -> #(answer, first)
        connect_request.Page(request:, ..) -> #(<<>>, request)
      }
      let sent =
        result.is_ok(glisten.send(connection, bytes_tree.from_bit_array(answer)))
      let relayed =
        sent
        && {
          first == <<>>
          || result.is_ok(relay(socket, pass, first, rules, limits))
        }
      case relayed {
        True -> {
          let signals = state.signals
          process.spawn(fn() { back(socket, connection, signals) })
          glisten.continue(tunnel)
        }
        False -> {
          shut(tunnel)
          glisten.stop()
        }
      }
    }
    Ok(#(socket, behind.Denied(answer))) -> {
      told(rule.Refused)
      turned_down(socket, answer, connection)
    }
    Ok(#(socket, behind.Missed(answer))) -> {
      told(rule.Missed)
      turned_down(socket, answer, connection)
    }
  }
}

/// Passes on why there is no tunnel.
fn turned_down(
  socket: mug.Socket,
  answer: BitArray,
  connection: Connection(Signal),
) -> Next {
  let answer = behind.remaining(socket, answer)
  let _ = glisten.send(connection, bytes_tree.from_bit_array(answer))
  let _ = mug.shutdown(socket)
  glisten.stop()
}

/// Copies what comes from behind. At its end the process of the connection
/// closes both sides: a socket closed from here would not tell it.
fn back(
  socket: mug.Socket,
  connection: Connection(Signal),
  signals: Subject(Signal),
) -> Nil {
  use <- exception.defer(fn() { process.send(signals, UpstreamClosed) })
  copy(socket, connection)
}

fn copy(socket: mug.Socket, connection: Connection(Signal)) -> Nil {
  case mug.receive(socket, timeout_milliseconds: 3_600_000) {
    Ok(bytes) ->
      case glisten.send(connection, bytes_tree.from_bit_array(bytes)) {
        Ok(Nil) -> copy(socket, connection)
        Error(_) -> Nil
      }
    Error(_) -> Nil
  }
}

fn refuse(connection: Connection(Signal), status: String) -> Next {
  let answer =
    "HTTP/1.1 "
    <> status
    <> "\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"
  let _ = glisten.send(connection, bytes_tree.from_string(answer))
  glisten.stop()
}

fn caller(connection: Connection(Signal)) -> String {
  case glisten.get_connection_info(connection) {
    Ok(info) -> glisten.ip_address_to_string(info.ip_address)
    Error(Nil) -> ""
  }
}
