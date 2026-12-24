//// The one call of the receiver for a send that is recorded as started.

import audit
import gleam/json
import gleam/string
import hub/context.{type Context}
import hub/gateway.{type Gateway}
import hub/record
import hub/send_record
import wisp

pub type Delivery {
  Delivery(
    turn_id: String,
    call_id: String,
    send_id: String,
    owner: String,
    tool: String,
    text: String,
  )
}

/// The result of the receiver. `Error` means that nobody answered: it may or
/// may not have been sent.
pub fn deliver(
  context: Context,
  gateway: Gateway,
  delivery: Delivery,
) -> Result(String, Nil) {
  let Delivery(turn_id:, call_id:, send_id:, owner:, tool:, text:) = delivery
  let body =
    json.object([
      #("tool", json.string(tool)),
      #("arguments", json.object([#("text", json.string(text))])),
      #("send_id", json.string(send_id)),
    ])
  let finished = send_record.entry(turn_id, send_id, owner, "send.finished", _)
  case gateway(json.to_string(body)) {
    Error(Nil) -> {
      record.keep(context, finished(audit.Unconfirmed))
      Error(Nil)
    }
    Ok(result) -> {
      let entry = finished(audit.Done)
      case send_record.store_result(context, turn_id, call_id, result, entry) {
        Ok(Nil) -> Nil
        Error(refusal) ->
          wisp.log_error("send result not saved: " <> string.inspect(refusal))
      }
      Ok(result)
    }
  }
}
