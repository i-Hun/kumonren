//// Frees a sandbox that nobody tells the end of: its launcher died during a
//// command, or could not reach the hub for too long. Nothing of the old work may
//// run beside the next turn, so the sandbox is stopped first. Its files stay.

import ffi
import gleam/erlang/process
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/sandbox_by_hub
import hub/sandbox_look.{type Box}
import pog
import session_sandboxes
import storage
import wisp

/// More than the ten minutes that the launcher gives a command, with what its
/// driver adds.
const longest_seconds = 900

/// The launcher answers only when it is done, within half a minute.
const answer_ms = 40_000

/// A stop takes a few seconds.
const quiet_ms = 30_000

const look_ms = 500

/// Succeeds when nothing runs in the sandbox of this name any more.
pub type Stop =
  fn(String) -> Result(Nil, StopError)

/// Why something may still run.
pub type StopError {
  NotAccepted(status: Int)
  NoReply(ffi.HttpFailure)
  LookFailed(sandbox_look.Failure)
  StillThere(state: String)
}

/// Stops the sandbox and waits until the launcher sees it stopped.
pub fn stop(box: Box) -> Result(Nil, StopError) {
  let reply =
    ffi.http_post(
      url: sandbox_look.address(box, "/stop"),
      headers: sandbox_look.headers(box),
      content_type: "application/json",
      body: <<"{}":utf8>>,
      timeout_ms: answer_ms,
    )
  case reply {
    Ok(#(204, _, _)) -> quiet(box, ffi.monotonic_ms() + quiet_ms)
    Ok(#(status, _, _)) -> Error(NotAccepted(status))
    Error(failure) -> Error(NoReply(failure))
  }
}

fn quiet(box: Box, deadline: Int) -> Result(Nil, StopError) {
  use state <- result.try(
    sandbox_look.state(box) |> result.map_error(LookFailed),
  )
  case state {
    "stopped" | "absent" -> Ok(Nil)
    _ ->
      case ffi.monotonic_ms() < deadline {
        False -> Error(StillThere(state))
        True -> {
          process.sleep(look_ms)
          quiet(box, deadline)
        }
      }
  }
}

/// Frees one sandbox at most, so that a launcher that is away delays other work
/// only once. What could not be stopped is tried again in a quarter of an hour.
pub fn free(
  database: pog.Connection,
  stop: Stop,
) -> Result(Nil, storage.Failure) {
  use taken <- result.try(session_sandboxes.take_stuck(
    database,
    longest_seconds,
  ))
  case taken {
    None -> Ok(Nil)
    Some(stuck) ->
      case stop(stuck.name) {
        Ok(Nil) ->
          stuck.close(sandbox_by_hub.done(
            _,
            "sandbox.stop",
            stuck.session_id,
            stuck.turn_id,
          ))
        Error(error) -> {
          wisp.log_warning(
            "sandbox "
            <> stuck.name
            <> " waits for the end of old work and was not stopped: "
            <> string.inspect(error),
          )
          Ok(Nil)
        }
      }
  }
}
