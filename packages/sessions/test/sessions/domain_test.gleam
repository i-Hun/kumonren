//// Rules of a turn, without a database.

import gleam/option.{None, Some}
import gleam/string
import sessions/domain
import sessions/read_session/rows
import sessions/stored_state

pub fn a_stop_request_changes_a_running_turn_test() -> Nil {
  assert stored_state.read(
      "running",
      stored_state.NotRequested,
      None,
      None,
      None,
    )
    == Ok(domain.Running)
  assert stored_state.read("running", stored_state.Requested, None, None, None)
    == Ok(domain.Stopping)
  assert stored_state.read("stopped", stored_state.Requested, None, None, None)
    == Ok(domain.Stopped)
}

pub fn impossible_stops_are_defects_test() -> Nil {
  let assert Error(_) =
    stored_state.read(
      "done",
      stored_state.Requested,
      None,
      Some("a"),
      Some("d"),
    )
  let assert Error(_) =
    stored_state.read("failed", stored_state.Requested, Some("c"), None, None)
  let assert Error(_) =
    stored_state.read("stopped", stored_state.NotRequested, None, None, None)
  let assert Error(_) =
    stored_state.read(
      "stopped",
      stored_state.Requested,
      None,
      Some("a"),
      Some("d"),
    )
  let assert Error(_) =
    stored_state.read("stopped", stored_state.Requested, Some("c"), None, None)
  let assert Error(_) =
    stored_state.read(
      "running",
      stored_state.Requested,
      None,
      Some("a"),
      Some("d"),
    )
  Nil
}

pub fn impossible_rows_are_defects_test() -> Nil {
  let assert Error(_) =
    stored_state.read(
      "running",
      stored_state.NotRequested,
      None,
      Some("a"),
      None,
    )
  let assert Error(_) =
    stored_state.read("done", stored_state.NotRequested, None, Some("a"), None)
  let assert Error(_) =
    stored_state.read(
      "done",
      stored_state.NotRequested,
      Some("c"),
      Some("a"),
      Some("d"),
    )
  let assert Error(_) =
    stored_state.read("failed", stored_state.NotRequested, None, None, None)
  let assert Error(_) =
    stored_state.read(
      "failed",
      stored_state.NotRequested,
      Some("c"),
      Some("a"),
      None,
    )
  let assert Error(_) =
    stored_state.read("lost", stored_state.NotRequested, None, None, None)
  let row =
    rows.TurnRow(
      "t-1",
      "done",
      stored_state.NotRequested,
      None,
      None,
      None,
      None,
    )
  let assert Error(_) = rows.entry(1, "text", Some(row))
  let assert Ok(entry) = rows.entry(1, "text", None)
  assert entry.turn == None
}

pub fn limits_pass_test() -> Nil {
  let long_answer = string.repeat("a", domain.answer_limit)
  let assert Ok(_) = domain.complete("t-1", 1, long_answer, "")
  let code = string.repeat("a", 64)
  let assert Ok(_) = domain.fail("t-1", 1, code)
  let assert Ok(_) = domain.open("t-1", "s-1", 1)
  let assert Ok(_) = domain.claim("worker-1", 1, domain.WithoutSandboxes)
  let assert Ok(_) = domain.claim("worker-1", 3600, domain.WithSandboxes)
  let assert Ok(_) = domain.renew("t-1", 1, 3600)
  let assert Ok(_) = domain.read("s-1")
  let assert Ok(_) = domain.stop("s-1", "t-1")
  let assert Ok(_) = domain.confirm("t-1", 1)
  Nil
}
