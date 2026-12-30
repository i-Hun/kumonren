//// Slice: bring one notice to its program. It is sent at least once: when the
//// answer or its record is lost, the same message goes again.

import gleam/option.{None, Some}
import pog.{type Connection} as _
import webhooks/deliver/decision.{type Step}
import webhooks/deliver/postgres
import webhooks/ports.{type Message, type SendError}

/// `send` answers why the program has not taken the message.
pub fn handle(
  database: Connection,
  key_id: String,
  number: Int,
  send: fn(Message) -> Result(Nil, SendError),
) -> Step {
  case postgres.find(database, key_id, number) |> decision.ready {
    Error(step) -> step
    Ok(message) ->
      case send(message) {
        Ok(Nil) ->
          decision.recorded(postgres.delivered(database, key_id, number), None)
        Error(error) -> {
          let reason = decision.send_reason(error)
          decision.recorded(
            postgres.failed(database, key_id, message.salt),
            Some(reason),
          )
        }
      }
  }
}
