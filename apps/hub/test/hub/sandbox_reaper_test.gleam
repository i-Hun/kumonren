//// The hub removes the sandbox of every ended turn of a team agent.

import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http.{Delete}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import hub/sandbox_reaper
import hub/support
import mist
import pog
import session_sandboxes
import sessions

type Ended {
  Turn(id: String, session: String, number: Int, name: String)
}

/// A claimed turn of a team session.
fn claimed(database: pog.Connection) -> Ended {
  let #(session, turn) = opened(database)
  claim(database, session, turn)
}

fn opened(database: pog.Connection) -> #(String, String) {
  let turns = sessions.postgres_turns(database)
  let session = support.fresh("reap")
  let assert Ok(sessions.Accepted(sequence:)) =
    sessions.accept_message(
      sessions.postgres(database),
      session_id: session,
      request_key: "r",
      text: "go",
      sandbox_name: sessions.per_turn_sandbox,
    )
  let turn = support.fresh("turn")
  let assert Ok(sessions.Opened(_)) =
    sessions.open_turn(turns, turn, session, sequence)
  #(session, turn)
}

fn claim(database: pog.Connection, session: String, turn: String) -> Ended {
  let turns = sessions.postgres_turns(database)
  let assert Ok(sessions.Claimed(turn_id:, claim_number:, sandbox_name:, ..)) =
    sessions.claim_turn(
      turns,
      support.fresh("claim"),
      900,
      sessions.with_sandboxes,
    )
  case turn_id == turn {
    True -> Turn(turn, session, claim_number, sandbox_name)
    False -> {
      let assert Ok(_) =
        sessions.fail_turn(turns, turn_id:, claim_number:, code: "drained")
      claim(database, session, turn)
    }
  }
}

fn operation() -> String {
  let digits = int.to_string(int.random(1_000_000_000) + 1_000_000_000)
  digits <> digits <> digits <> "ab"
}

/// The names that one pass asked to remove.
fn pass(
  database: pog.Connection,
  outcome: fn(String) -> Result(Nil, sandbox_reaper.RemoveError),
) -> List(String) {
  let asked: Subject(String) = process.new_subject()
  let assert Ok(Nil) =
    sandbox_reaper.pass(
      database,
      removal(fn(name) {
        process.send(asked, name)
        outcome(name)
      }),
    )
  received(asked)
}

/// A stand-in for tests of sandbox removal, not mailbox cleanup.
pub fn removal(remove: sandbox_reaper.Remove) -> sandbox_reaper.Launcher {
  sandbox_reaper.Launcher(
    remove:,
    clear_mailbox: fn(_, _) {
      Error(sandbox_reaper.SandboxNotAbsent("unknown"))
    },
    stop: fn(_) { panic as "unexpected stop" },
  )
}

fn received(asked: Subject(String)) -> List(String) {
  case process.receive(asked, 0) {
    Ok(name) -> [name, ..received(asked)]
    Error(Nil) -> []
  }
}

fn removes(database: pog.Connection, turn: String) -> Bool {
  list.contains(
    pass(database, fn(_) { Ok(Nil) }),
    session_sandboxes.turn_name(turn),
  )
}

fn database(run: fn(pog.Connection, sessions.TurnStore) -> Nil) -> Nil {
  use database <- support.with_database
  support.drain(support.with_sandboxes(support.hub(database, None)))
  run(database, sessions.postgres_turns(database))
}

pub fn a_finished_turn_loses_its_sandbox_once_test() -> Nil {
  use database, turns <- database
  let turn = claimed(database)
  assert !removes(database, turn.id)
  let assert Ok(_) =
    sessions.complete_turn(turns, turn.id, turn.number, "done", "")
  assert removes(database, turn.id)
  assert !removes(database, turn.id)
}

pub fn a_failed_turn_loses_its_sandbox_test() -> Nil {
  use database, turns <- database
  let turn = claimed(database)
  let assert Ok(_) = sessions.fail_turn(turns, turn.id, turn.number, "broke")
  assert removes(database, turn.id)
}

pub fn a_stop_before_any_claim_removes_the_sandbox_test() -> Nil {
  use database, turns <- database
  let #(session, turn) = opened(database)
  let assert Ok(sessions.StoppedNow) = sessions.stop_turn(turns, session, turn)
  assert removes(database, turn)
}

pub fn a_stopped_claimed_turn_loses_its_sandbox_after_the_stop_test() -> Nil {
  use database, turns <- database
  let turn = claimed(database)
  let assert Ok(sessions.StopAsked) =
    sessions.stop_turn(turns, turn.session, turn.id)
  assert !removes(database, turn.id)
  let assert Ok(_) = sessions.confirm_stop(turns, turn.id, turn.number)
  assert removes(database, turn.id)
}

pub fn a_waiting_turn_keeps_its_sandbox_test() -> Nil {
  use database, _ <- database
  let turn = claimed(database)
  let assert Ok(_) =
    pog.transaction(database, fn(transaction) {
      sessions.wait_claim(
        transaction,
        turn.id,
        turn.number,
        Some("2999-01-01T00:00:00Z"),
      )
    })
  assert !removes(database, turn.id)
  let assert Ok(_) =
    sessions.stop_turn(sessions.postgres_turns(database), turn.session, turn.id)
  assert removes(database, turn.id)
}

pub fn an_open_operation_leaves_the_sandbox_to_be_removed_again_test() -> Nil {
  use database, turns <- database
  let turn = claimed(database)
  let id = operation()
  assert session_sandboxes.admit(
      database,
      id,
      turn.name,
      "command",
      turn.id,
      turn.session,
      turn.number,
      fn(_, _) { Ok(Nil) },
    )
    == Ok(sessions.operation_changed)
  let assert Ok(_) = sessions.fail_turn(turns, turn.id, turn.number, "broke")
  assert removes(database, turn.id)
  assert removes(database, turn.id)
  assert session_sandboxes.finish(database, id)
    == Ok(sessions.operation_changed)
  assert removes(database, turn.id)
  assert !removes(database, turn.id)
}

pub fn a_failed_removal_is_tried_again_and_holds_up_no_other_test() -> Nil {
  use database, turns <- database
  let first = claimed(database)
  let assert Ok(_) = sessions.fail_turn(turns, first.id, first.number, "broke")
  let second = claimed(database)
  let assert Ok(_) =
    sessions.fail_turn(turns, second.id, second.number, "broke")
  let asked =
    pass(database, fn(name) {
      case name == first.name {
        True -> Error(sandbox_reaper.OtherStatus(503))
        False -> Ok(Nil)
      }
    })
  assert list.contains(asked, first.name)
  assert list.contains(asked, second.name)
  assert removes(database, first.id)
  assert !removes(database, second.id)
}

pub fn the_launcher_is_asked_with_its_token_test() -> Nil {
  let seen = process.new_subject()
  let ports = process.new_subject()
  let assert Ok(server) =
    mist.new(fn(request) {
      process.send(seen, #(
        request.method,
        request.path,
        request.get_header(request, "authorization"),
      ))
      let status = case request.path {
        "/v1/sandboxes/turn-ok" -> 204
        _ -> 503
      }
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.new()))
    })
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(ports, port) })
    |> mist.start
  let assert Ok(port) = process.receive(ports, 2000)
  let remove =
    sandbox_reaper.launcher(
      "http://127.0.0.1:" <> int.to_string(port),
      "launcher-token",
    ).remove
  assert remove("turn-ok") == Ok(Nil)
  let assert Error(_) = remove("turn-no")
  let assert Ok(#(method, path, token)) = process.receive(seen, 0)
  assert method == Delete
  assert path == "/v1/sandboxes/turn-ok"
  assert token == Ok("Bearer launcher-token")
  process.unlink(server.pid)
  process.send_exit(server.pid)
}
