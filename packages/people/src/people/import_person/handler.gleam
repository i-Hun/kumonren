//// Slice: take over a person of another platform, by what the provider calls
//// them.

import gleam/bool
import gleam/string
import people/domain

/// `id` is for a person who was never here before.
pub type Command {
  Command(
    id: String,
    issuer: String,
    subject: String,
    name: String,
    shut_out: Bool,
  )
}

/// Why nothing was done.
pub type Refusal(error) {
  /// The issuer or the subject is empty, or holds the null character.
  NotIdentified
  /// The local user is nobody's to make: they are here or not.
  LocalIssuer
  Failed(error)
}

pub fn handle(
  write: fn(Command) -> Result(written, error),
  command: Command,
) -> Result(written, Refusal(error)) {
  let Command(issuer:, subject:, name:, ..) = command
  let unusable = fn(text) {
    string.trim(text) == "" || string.contains(text, "\u{0000}")
  }
  use <- bool.guard(unusable(issuer) || unusable(subject), Error(NotIdentified))
  use <- bool.guard(issuer == domain.local_issuer, Error(LocalIssuer))
  case write(Command(..command, name: domain.shown_name(name, subject))) {
    Ok(written) -> Ok(written)
    Error(error) -> Error(Failed(error))
  }
}
