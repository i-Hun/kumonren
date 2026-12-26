//// Slice: an exchange that another platform had, a message and its answer. It
//// gets a turn that is done, so that no engine ever works on it.

import gleam/result
import gleam/time/timestamp.{type Timestamp}
import sessions/domain

/// How the request key and the turn id of an imported message begin.
pub const prefix = "import-"

pub type Command {
  Command(
    session_id: String,
    /// Names the message among all of an installation.
    id: String,
    text: String,
    answer: String,
    sandbox_name: String,
    /// When the other platform got the message.
    at: Timestamp,
  )
}

/// Why nothing was written.
pub type Stop(error) {
  Invalid(domain.Invalid)
  Failed(error)
}

/// The rules of an answer are those of a turn that runs here. The rules of the
/// message are checked where it is accepted.
pub fn handle(
  write: fn(Command) -> Result(written, error),
  command: Command,
) -> Result(written, Stop(error)) {
  use _ <- result.try(
    domain.complete(
      turn_id: prefix <> command.id,
      claim_number: 1,
      answer: command.answer,
      private_draft: "",
    )
    |> result.map_error(Invalid),
  )
  write(command) |> result.map_error(Failed)
}
