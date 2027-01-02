//// The pool forgets a connection that the server closed while a caller held it,
//// and one whose server went away without a word. The tests end only backends
//// and connections of their own pools.

import envoy
import gleam/bytes_tree
import gleam/dynamic/decode
import gleam/erlang/process.{type Pid, type Subject}
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/actor
import gleam/uri
import glisten
import glisten/transport
import hub/schema
import hub/support
import mug
import pog
import storage

pub fn connection_closed_while_held_is_not_used_again_test() -> Nil {
  // One connection, so a dead one cannot hide behind healthy ones.
  use database <- support.with_database
  use other <- support.with_database

  let held =
    pog.transaction(database, fn(connection) {
      let assert Ok(pog.Returned(rows: [backend], ..)) =
        pog.query("select pg_backend_pid()")
        |> pog.returning(decode.at([0], decode.int))
        |> pog.execute(connection)
      // Ended from outside, between two queries of the holder: the connection
      // is told by its socket, not by a query of the caller.
      let assert Ok(_) =
        // Returns once the backend is gone, however busy the server is.
        pog.query("select pg_terminate_backend($1, 10000)")
        |> pog.parameter(pog.int(backend))
        |> pog.execute(other)
      // The pool connects again while the caller still holds the old one. The
      // old connection process first reports its end, slow in a new node.
      process.sleep(3000)
      Error(Nil)
    })
  let assert Error(_) = held

  list.repeat(Nil, 4)
  |> list.each(fn(_) {
    let assert Ok(_) = pog.query("select 1") |> pog.execute(database)
  })
}

/// A machine that lost its power closes no connection. The pool itself is the
/// first to ask an idle one, and no caller is there to give up for it.
pub fn connection_to_a_silent_server_is_replaced_test() -> Nil {
  let answering = process.new_subject()
  let started = pool_behind_relay(answering, mute: 0)
  assert ready_within(started.data, seconds: 5)

  // The connection stays open and says nothing any more. New ones work.
  silence(answering)
  // By then the pool has asked it.
  process.sleep(3000)
  assert !schema.ready(started.data, ended: fn(_) { Nil })
  assert ready_within(started.data, seconds: 10)
  process.send_exit(started.pid)
}

/// A machine that loses its power while somebody signs in, or a new one that
/// takes connections before it can answer. The pool signs in twice: once to read
/// the types.
pub fn a_sign_in_without_an_answer_is_given_up_test() -> Nil {
  let started = pool_behind_relay(process.new_subject(), mute: 2)
  process.sleep(1000)
  assert !schema.ready(started.data, ended: fn(_) { Nil })
  assert ready_within(started.data, seconds: 20)
  process.send_exit(started.pid)
}

/// A pool of one connection to a relay that answers none of its first `mute`
/// clients.
fn pool_behind_relay(
  answering: Subject(Pid),
  mute mute: Int,
) -> actor.Started(pog.Connection) {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(url) = uri.parse(url)
  let assert Some(host) = url.host
  let clients = clients()
  let port =
    relay(host, option.unwrap(url.port, 5432), answering, fn() {
      process.call(clients, 1000, fn(reply) { reply }) > mute
    })
  let url = uri.Uri(..url, host: Some("127.0.0.1"), port: Some(port))
  let name = process.new_name("silent_pool")
  let assert Ok(pool) = storage.fail_fast_pool(name, uri.to_string(url), 1)
  let assert Ok(started) = pog.start(pool)
  started
}

/// Counts the clients of a relay: the first one is told 1.
fn clients() -> Subject(Subject(Int)) {
  let assert Ok(counter) =
    actor.new(1)
    |> actor.on_message(fn(count, reply) {
      process.send(reply, count)
      actor.continue(count + 1)
    })
    |> actor.start
  counter.data
}

fn ready_within(database: pog.Connection, seconds seconds: Int) -> Bool {
  case schema.ready(database, ended: fn(_) { Nil }) {
    True -> True
    False if seconds <= 0 -> False
    False -> {
      process.sleep(1000)
      ready_within(database, seconds: seconds - 1)
    }
  }
}

fn silence(answering: Subject(Pid)) -> Nil {
  case process.receive(answering, within: 0) {
    Ok(answers) -> {
      process.kill(answers)
      silence(answering)
    }
    Error(Nil) -> Nil
  }
}

/// Stands between the pool and PostgreSQL. Tells for each connection the process
/// that brings the answers back, if this client gets any.
fn relay(
  host: String,
  port: Int,
  answering: Subject(Pid),
  is_answered: fn() -> Bool,
) -> Int {
  let listener = process.new_name("silent_relay")
  let assert Ok(_) =
    glisten.new(
      fn(client: glisten.Connection(Nil)) {
        let assert Ok(server) = mug.connect(mug.new(host, port:))
        case is_answered() {
          True ->
            process.send(
              answering,
              process.spawn_unlinked(fn() { answers(server, client) }),
            )
          False -> Nil
        }
        #(server, None)
      },
      fn(server, message, _) {
        case message {
          glisten.Packet(bytes) -> {
            let _ = mug.send(server, bytes)
            glisten.continue(server)
          }
          glisten.User(Nil) -> glisten.continue(server)
        }
      },
    )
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
