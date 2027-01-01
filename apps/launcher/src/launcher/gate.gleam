//// The proxy of the sandboxes on Kubernetes. It lets through only the hosts
//// that the sandbox of the caller has now, and hands the connection on to
//// Smokescreen, which looks up the name and refuses private addresses. Only the
//// hosts that the operator calls private go to a Smokescreen that lets some of
//// those through. The gate takes nothing but `CONNECT host:port` and sends a
//// request of its own, so no header of a sandbox gets there. It relays nothing
//// of a caller before Smokescreen agreed, and closes a tunnel once its host
//// leaves the list. Every refusal is told with the sandbox, every tunnel that was
//// opened, and every allowed host that was not reached.

import exception
import gleam/bit_array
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
import launcher/slots.{type Slots}
import mug
import sandbox

/// The proxy behind this one.
pub type Upstream {
  Upstream(host: String, port: Int)
}

/// Which proxy a host goes to: `private` for those that the operator names as
/// private, when there is one, and `public` for all others.
pub fn behind(
  ceiling: List(sandbox.Host),
  public public: Upstream,
  private private: Option(Upstream),
) -> fn(String) -> Upstream {
  fn(host) {
    case private, sandbox.may_be_private(ceiling, host) {
      Some(private), True -> private
      Some(_), False | None, _ -> public
    }
  }
}

/// No sandbox has this address, or nobody can tell which.
pub type Stranger {
  UnknownCaller
}

pub type Rules {
  Rules(
    /// The sandbox that has this address.
    caller: fn(String) -> Result(String, Stranger),
    /// Whether this sandbox may reach this host now.
    may: fn(String, String) -> Bool,
    /// Hears the sandbox and the host, or why its request was not read.
    refused: fn(String, String) -> Nil,
    /// Hears the sandbox and the host of a tunnel that was opened.
    passed: fn(String, String) -> Nil,
    /// Hears the sandbox and the host that it may reach and did not.
    missed: fn(String, String) -> Nil,
  )
}

/// How long a request may take to arrive, and how many connections one caller
/// may have open.
pub type Limits {
  Limits(head_ms: Int, per_caller: Int)
}

pub const limits = Limits(head_ms: 10_000, per_caller: 64)

type Stage {
  Head(BitArray)
  Tunnel(socket: mug.Socket, sandbox: String, host: String)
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
  upstream: fn(String) -> Upstream,
  bind bind: String,
  listen listen: Int,
) -> ChildSpecification(Nil) {
  supervision.supervisor(fn() { start(rules, upstream, limits, bind:, listen:) })
  |> supervision.map_data(fn(_) { Nil })
}

pub fn start(
  rules: Rules,
  upstream: fn(String) -> Upstream,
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
          Packet(bytes) -> receive(state, bytes, connection, rules, upstream)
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
    Tunnel(socket:, ..) -> {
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
  upstream: fn(String) -> Upstream,
) -> Next {
  case state.stage, state.over {
    Tunnel(socket:, sandbox:, host:), _ ->
      case relay(socket, sandbox, host, bytes, rules) {
        True -> glisten.continue(state)
        False -> {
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
        Some(Ok(#(host, rest))) ->
          case rules.caller(caller(connection)) {
            Error(UnknownCaller) -> refuse(connection, "403 Forbidden")
            Ok(sandbox) ->
              case rules.may(sandbox, host) {
                False -> {
                  rules.refused(sandbox, host)
                  refuse(connection, "403 Forbidden")
                }
                True ->
                  open(state, connection, rules, upstream, sandbox, host, rest)
              }
          }
      }
    }
  }
}

/// Sends bytes of the caller on, unless the host has left the list meanwhile.
fn relay(
  socket: mug.Socket,
  sandbox: String,
  host: String,
  bytes: BitArray,
  rules: Rules,
) -> Bool {
  case rules.may(sandbox, host) {
    True -> result.is_ok(mug.send(socket, bytes))
    False -> {
      rules.refused(sandbox, host)
      False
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
    Ok(sandbox) -> rules.refused(sandbox, what)
    Error(UnknownCaller) -> Nil
  }
  refuse(connection, status)
}

fn open(
  state: State,
  connection: Connection(Signal),
  rules: Rules,
  upstream: fn(String) -> Upstream,
  sandbox: String,
  host: String,
  rest: BitArray,
) -> Next {
  let Upstream(host: proxy, port:) = upstream(host)
  case behind.greet(proxy, port, host) {
    Error(behind.NoTunnel) -> {
      rules.missed(sandbox, host)
      refuse(connection, "502 Bad Gateway")
    }
    Ok(#(socket, behind.Agreed(answer))) -> {
      rules.passed(sandbox, host)
      let tunnel = State(..state, stage: Tunnel(socket, sandbox, host))
      let sent =
        result.is_ok(glisten.send(connection, bytes_tree.from_bit_array(answer)))
      let relayed =
        sent
        && case rest {
          <<>> -> True
          _ -> relay(socket, sandbox, host, rest, rules)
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
      rules.refused(sandbox, host)
      turned_down(socket, answer, connection)
    }
    Ok(#(socket, behind.Missed(answer))) -> {
      rules.missed(sandbox, host)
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
