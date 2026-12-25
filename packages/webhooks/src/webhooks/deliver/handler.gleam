//// Slice: bring one notice to its program. It is sent at least once: when the
//// answer or its record is lost, the same message goes again.

import webhooks/ports.{type Message, type Store}

pub type Step {
  Finished
  /// Try again later.
  Later(reason: String)
  GaveUp(reason: String)
}

/// `send` answers why the program has not taken the message.
pub fn handle(store: Store, send: fn(Message) -> Result(Nil, String)) -> Step {
  case store.find() {
    Error(reason) -> Later(reason)
    Ok(ports.Delivered) -> Finished
    Ok(ports.Missed) -> GaveUp("a day has passed")
    Ok(ports.Held) -> Later("the address is off or has just failed")
    Ok(ports.Due(message)) ->
      case send(message) {
        Ok(Nil) ->
          case store.delivered() {
            Ok(Nil) -> Finished
            Error(reason) -> Later(reason)
          }
        Error(reason) ->
          case store.failed(message) {
            Ok(Nil) -> Later(reason)
            Error(unkept) -> Later(reason <> "; " <> unkept)
          }
      }
  }
}
