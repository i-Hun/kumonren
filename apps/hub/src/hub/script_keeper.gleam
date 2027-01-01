//// Keeps the sandbox of a waiting program awake. The launcher stops a sandbox
//// that runs no command for a while, by default sooner than an approval ends,
//// and with it the processes of the program. A command counts as use.

import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision
import gleam/result
import gleam/string
import hub/sandbox_look.{Box, Report}
import pog
import sessions
import storage
import wisp

/// Far shorter than any useful idle time of a sandbox.
const every_ms = 30_000

const seconds = 5

const answer_ms = 10_000

/// Runs a command that does nothing in the sandbox of this name.
pub type Touch =
  fn(String) -> Result(Nil, Failure)

/// Why a sandbox may fall asleep all the same.
pub type Failure {
  NoAnswer(sandbox_look.Failure)
  CommandFailed(exit_code: Int, timed_out: Bool)
}

/// The launcher, asked with its own token.
pub fn launcher(url: String, token: String) -> Touch {
  fn(name) {
    case sandbox_look.run(Box(url, token, name), "true", seconds, answer_ms) {
      Ok(Report(exit_code: 0, timed_out: False, ..)) -> Ok(Nil)
      Ok(Report(exit_code:, timed_out:, ..)) ->
        Error(CommandFailed(exit_code:, timed_out:))
      Error(failure) -> Error(NoAnswer(failure))
    }
  }
}

/// One touch of every sandbox where a program waits. A failure is logged and
/// the next pass tries again.
pub fn pass(
  database: pog.Connection,
  touch: Touch,
) -> Result(Nil, storage.Failure) {
  use names <- result.map(sessions.script_mailboxes.parked(database))
  use name <- list.each(names)
  case touch(name) {
    Ok(Nil) -> Nil
    Error(why) ->
      wisp.log_warning(
        "sandbox " <> name <> " not kept awake: " <> string.inspect(why),
      )
  }
}

pub fn supervised(
  database: pog.Connection,
  touch: Touch,
) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(database, touch, period_ms: every_ms) })
}

/// The first pass comes after `period_ms`.
pub fn start(
  database: pog.Connection,
  touch: Touch,
  period_ms period_ms: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(tick: Subject(Nil)) {
    process.send_after(tick, period_ms, Nil)
    actor.initialised(tick) |> Ok
  })
  |> actor.on_message(fn(tick, _) {
    case pass(database, touch) {
      Ok(Nil) -> Nil
      Error(failure) ->
        wisp.log_warning(
          "sandboxes not kept awake: " <> string.inspect(failure),
        )
    }
    process.send_after(tick, period_ms, Nil)
    actor.continue(tick)
  })
  |> actor.start
}
