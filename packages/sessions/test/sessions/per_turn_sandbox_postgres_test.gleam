//// A team session asks for a sandbox of each turn: the turn is named after
//// itself, keeps that name while it waits and is listed for removal once it
//// ended. Personal sessions keep their sandbox.

import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/string
import pog
import sessions
import sessions/support
import storage

fn claim_own(
  turns: sessions.TurnStore,
  session: String,
) -> #(String, Int, String) {
  let assert Ok(sessions.Claimed(
    turn_id:,
    session_id:,
    claim_number:,
    sandbox_name:,
    ..,
  )) =
    sessions.claim_turn(
      turns,
      support.fresh("claim"),
      600,
      sessions.with_sandboxes,
    )
  case session_id == session {
    True -> #(turn_id, claim_number, sandbox_name)
    False -> {
      let assert Ok(_) =
        sessions.fail_turn(turns, turn_id:, claim_number:, code: "drained")
      claim_own(turns, session)
    }
  }
}

fn started(
  turns: sessions.TurnStore,
  messages: sessions.MessageStore,
  sandbox: String,
) -> #(String, String) {
  let session = support.fresh("per-turn")
  let sequence = support.message_in(messages, session, sandbox, "go")
  #(session, support.open_turn(turns, session, sequence))
}

/// Whether an operation may still reach a sandbox.
type Operations {
  Settled
  Pending
}

/// The sandbox of this turn to remove.
fn ended(
  database: pog.Connection,
  turn: String,
) -> List(#(String, Operations)) {
  let assert Ok(all) = sessions.sandbox_operations.ended(database)
  use sandbox <- list.filter_map(all)
  case sandbox.turn_id == turn {
    True ->
      case sandbox.mark_removed {
        Some(_) -> Ok(#(sandbox.name, Settled))
        option.None -> Ok(#(sandbox.name, Pending))
      }
    False -> Error(Nil)
  }
}

pub fn a_turn_of_a_team_session_has_its_own_sandbox_through_a_wait_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let #(session, turn) = started(turns, messages, sessions.per_turn_sandbox)
  let #(claimed, number, name) = claim_own(turns, session)
  assert #(claimed, name)
    == #(turn, sessions.sandbox_operations.turn_name(turn))
  let assert Ok(_) =
    pog.transaction(database, fn(transaction) {
      sessions.wait_claim(
        transaction,
        turn,
        number,
        Some("2000-01-01T00:00:00Z"),
      )
    })
  assert ended(database, turn) == []
  // The deadline passed, so the turn comes again with the same sandbox.
  let #(_, number, name) = claim_own(turns, session)
  assert name == sessions.sandbox_operations.turn_name(turn)
  assert ended(database, turn) == []
  let assert Ok(_) =
    sessions.fail_turn(turns, turn_id: turn, claim_number: number, code: "x")
  assert ended(database, turn)
    == [#(sessions.sandbox_operations.turn_name(turn), Settled)]
  let assert Ok([Some(mark)]) =
    sessions.sandbox_operations.ended(database)
    |> result.map(
      list.filter_map(_, fn(sandbox) {
        case sandbox.turn_id == turn {
          True -> Ok(sandbox.mark_removed)
          False -> Error(Nil)
        }
      }),
    )
  // A note that cannot be written leaves the sandbox to the next pass.
  assert mark(fn(_) { Error(storage.Unavailable) })
    == Error(storage.Unavailable)
  assert ended(database, turn) != []
  let assert Ok(Nil) = mark(fn(_) { Ok(Nil) })
  assert ended(database, turn) == []
}

pub fn an_open_operation_leaves_the_sandbox_unsettled_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let #(session, turn) = started(turns, messages, sessions.per_turn_sandbox)
  let #(_, number, name) = claim_own(turns, session)
  let operation = support.operation_id()
  assert sessions.sandbox_operations.admit(
      database,
      operation,
      name,
      "command",
      turn,
      session,
      number,
      fn(_, _) { Ok(Nil) },
    )
    == Ok(sessions.operation_changed)
  let assert Ok(_) = sessions.stop_turn(turns, session, turn)
  let assert Ok(_) = sessions.confirm_stop(turns, turn, number)
  assert ended(database, turn) == [#(name, Pending)]
  assert sessions.sandbox_operations.finish(database, operation)
    == Ok(sessions.operation_changed)
  assert ended(database, turn) == [#(name, Settled)]
}

pub fn a_personal_turn_is_never_listed_for_removal_test() -> Nil {
  use turns, messages, database <- support.with_turns
  let name = support.fresh("person")
  let #(session, turn) = started(turns, messages, name)
  let #(_, number, sandbox) = claim_own(turns, session)
  assert sandbox == name
  let assert Ok(_) =
    sessions.fail_turn(turns, turn_id: turn, claim_number: number, code: "x")
  assert ended(database, turn) == []
}

/// Turn ids of the hub are 32 characters, and OpenShell takes 19.
pub fn the_name_of_a_turn_sandbox_fits_every_driver_test() -> Nil {
  use turns, messages, _ <- support.with_turns
  let session = support.fresh("per-turn")
  let sequence =
    support.message_in(messages, session, sessions.per_turn_sandbox, "go")
  let turn = support.operation_id()
  let assert Ok(_) =
    sessions.open_turn(turns, turn, session, message_sequence: sequence)
  let #(_, _, name) = claim_own(turns, session)
  assert name == sessions.sandbox_operations.turn_name(turn)
  assert string.length(name) == 19
}

pub fn every_personal_disk_is_named_once_test() -> Nil {
  use _, messages, database <- support.with_turns
  let name = support.fresh("disk")
  let team = support.fresh("team-session")
  support.message_in(messages, support.fresh("session"), name, "first")
  support.message_in(messages, support.fresh("session"), name, "second")
  support.message_in(messages, team, sessions.per_turn_sandbox, "team")

  let assert Ok(names) = sessions.sandbox_operations.personal(database)

  assert list.count(names, fn(one) { one == name }) == 1
  assert !list.contains(names, sessions.per_turn_sandbox)
}
