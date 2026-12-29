//// A relay between the hub and PostgreSQL that hears every statement. The
//// driver prepares each one anew, so a `Parse` message is a statement that the
//// database has to plan.

import envoy
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/uri
import glisten
import glisten/transport
import mug
import pog
import storage

type State {
  State(server: mug.Socket, unread: BitArray, started: Bool)
}

/// A pool of one connection through the relay, and its statements.
pub fn with_database(run: fn(pog.Connection, Subject(String)) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(url) = uri.parse(url)
  let assert Some(host) = url.host
  let heard = process.new_subject()
  let relay = relay(host, option.unwrap(url.port, 5432), heard)
  let url = uri.Uri(..url, host: Some("127.0.0.1"), port: Some(relay))
  let assert Ok(pool) =
    storage.pool(process.new_name("counted_pool"), uri.to_string(url), 1)
  let assert Ok(started) = pog.start(pool)
  run(started.data, heard)
  process.send_exit(started.pid)
}

/// The statements of `work`, in order, each without its comment.
pub fn statements(heard: Subject(String), work: fn() -> Nil) -> List(String) {
  capture(heard, work).1
}

pub fn capture(
  heard: Subject(String),
  work: fn() -> value,
) -> #(value, List(String)) {
  let _ = drain(heard)
  let value = work()
  #(value, drain(heard))
}

fn drain(heard: Subject(String)) -> List(String) {
  case process.receive(heard, within: 0) {
    Ok(statement) -> [without_comment(statement), ..drain(heard)]
    Error(Nil) -> []
  }
}

fn without_comment(statement: String) -> String {
  string.split(statement, "\n")
  |> list.filter(fn(line) { !string.starts_with(line, "--") && line != "" })
  |> string.join(" ")
}

fn relay(host: String, port: Int, heard: Subject(String)) -> Int {
  let listener = process.new_name("statement_relay")
  let assert Ok(_) =
    glisten.new(
      fn(client: glisten.Connection(Nil)) {
        let assert Ok(server) = mug.connect(mug.new(host, port:))
        process.spawn(fn() { answers(server, client) })
        #(State(server:, unread: <<>>, started: False), None)
      },
      fn(state, message, _) {
        case message {
          glisten.Packet(bytes) -> {
            let state = hear(state, bytes, heard)
            // Heard before the server gets it, so before its answer.
            let _ = mug.send(state.server, bytes)
            glisten.continue(state)
          }
          glisten.User(Nil) -> glisten.continue(state)
        }
      },
    )
    |> glisten.with_close(fn(state) {
      let _ = mug.shutdown(state.server)
      Nil
    })
    |> glisten.with_listener_name(listener)
    |> glisten.start(0)
  glisten.get_server_info(listener, 5000).port
}

fn answers(server: mug.Socket, client: glisten.Connection(Nil)) -> Nil {
  case mug.receive(server, 60_000) {
    Error(_) -> Nil
    Ok(bytes) -> {
      let _ =
        transport.send(
          client.transport,
          client.socket,
          bytes_tree.from_bit_array(bytes),
        )
      answers(server, client)
    }
  }
}

/// The first message of a connection has no type.
fn hear(state: State, bytes: BitArray, heard: Subject(String)) -> State {
  let unread = bit_array.append(state.unread, bytes)
  case state.started, unread {
    False, <<size:32, rest:bytes>> ->
      case bit_array.slice(rest, size - 4, 0) {
        Ok(_) ->
          State(..state, started: True, unread: skip(rest, size - 4))
          |> hear(<<>>, heard)
        Error(Nil) -> State(..state, unread:)
      }
    True, <<kind, size:32, rest:bytes>> ->
      case bit_array.slice(rest, 0, size - 4) {
        Ok(body) -> {
          // "P", the name of the statement and its text.
          case kind, body {
            80, <<0, text:bytes>> -> process.send(heard, first_text(text))
            _, _ -> Nil
          }
          hear(State(..state, unread: skip(rest, size - 4)), <<>>, heard)
        }
        Error(Nil) -> State(..state, unread:)
      }
    _, _ -> State(..state, unread:)
  }
}

fn skip(bytes: BitArray, count: Int) -> BitArray {
  let size = bit_array.byte_size(bytes)
  let assert Ok(rest) = bit_array.slice(bytes, count, size - count)
  rest
}

fn first_text(bytes: BitArray) -> String {
  case bit_array.to_string(bytes) {
    Ok(text) ->
      case string.split_once(text, "\u{0000}") {
        Ok(#(text, _)) -> text
        Error(Nil) -> text
      }
    // The numbers of the parameter types follow the text.
    Error(Nil) -> {
      let size = bit_array.byte_size(bytes)
      let assert Ok(shorter) = bit_array.slice(bytes, 0, int.max(size - 1, 0))
      first_text(shorter)
    }
  }
}
