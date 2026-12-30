//// The outcome of a delivery job from the notice and its recorded attempt.

import gleam/int
import gleam/option.{type Option, None, Some}
import webhooks/ports.{
  type Message, type SendError, type Standing, type StoreError,
}

/// What becomes of the job. A reason is kept with it.
pub type Step {
  Finished
  /// Try again later.
  Later(reason: String)
  GaveUp(reason: String)
}

pub fn ready(found: Result(Standing, StoreError)) -> Result(Message, Step) {
  case found {
    Error(error) -> Error(Later(store_error_to_string(error)))
    Ok(ports.Delivered) -> Error(Finished)
    Ok(ports.Missed) -> Error(GaveUp("a day has passed"))
    Ok(ports.Held) -> Error(Later("the address is off or has just failed"))
    Ok(ports.Due(message)) -> Ok(message)
  }
}

pub fn recorded(
  result: Result(Nil, StoreError),
  send_failure: Option(String),
) -> Step {
  case result, send_failure {
    Ok(Nil), None -> Finished
    Ok(Nil), Some(reason) -> Later(reason)
    Error(error), None -> Later(store_error_to_string(error))
    Error(error), Some(reason) ->
      Later(reason <> "; " <> store_error_to_string(error))
  }
}

fn store_error_to_string(error: StoreError) -> String {
  case error {
    ports.NoSuchNotice -> "no such notice"
    ports.UnreadableNotice -> "a notice that cannot be read"
    ports.NotStored(detail:) -> detail
  }
}

pub fn send_reason(error: SendError) -> String {
  case error {
    ports.HostNotListed -> "the host is not listed any more"
    ports.OtherStatus(status:) -> "HTTP " <> int.to_string(status)
    ports.NoAnswer -> "no answer in time"
    ports.CertificateRefused -> "the certificate was refused"
    ports.NoConnection -> "no connection"
    ports.ConnectionBroke -> "the connection broke"
  }
}
