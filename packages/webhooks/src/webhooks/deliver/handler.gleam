//// Slice: bring one notice to its program. It is sent at least once: when the
//// answer or its record is lost, the same message goes again.

import gleam/int
import webhooks/ports.{type Message, type SendError, type Store, type StoreError}

/// What becomes of the job. A reason is kept with it.
pub type Step {
  Finished
  /// Try again later.
  Later(reason: String)
  GaveUp(reason: String)
}

/// `send` answers why the program has not taken the message.
pub fn handle(
  store: Store,
  send: fn(Message) -> Result(Nil, SendError),
) -> Step {
  case store.find() {
    Error(error) -> Later(store_error_to_string(error))
    Ok(ports.Delivered) -> Finished
    Ok(ports.Missed) -> GaveUp("a day has passed")
    Ok(ports.Held) -> Later("the address is off or has just failed")
    Ok(ports.Due(message)) ->
      case send(message) {
        Ok(Nil) ->
          case store.delivered() {
            Ok(Nil) -> Finished
            Error(error) -> Later(store_error_to_string(error))
          }
        Error(error) -> {
          let reason = send_error_to_string(error)
          case store.failed(message) {
            Ok(Nil) -> Later(reason)
            Error(unkept) ->
              Later(reason <> "; " <> store_error_to_string(unkept))
          }
        }
      }
  }
}

fn store_error_to_string(error: StoreError) -> String {
  case error {
    ports.NoSuchNotice -> "no such notice"
    ports.UnreadableNotice -> "a notice that cannot be read"
    ports.NotStored(detail:) -> detail
  }
}

fn send_error_to_string(error: SendError) -> String {
  case error {
    ports.HostNotListed -> "the host is not listed any more"
    ports.OtherStatus(status:) -> "HTTP " <> int.to_string(status)
    ports.NoAnswer -> "no answer in time"
    ports.CertificateRefused -> "the certificate was refused"
    ports.NoConnection -> "no connection"
    ports.ConnectionBroke -> "the connection broke"
  }
}
