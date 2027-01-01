//// Commands that a person types in a chat or on the web.

import gleam/http/request
import gleam/json
import gleam/option.{type Option, None}
import gleam/result
import hub/context.{type Context}
import hub/file_api
import hub/message_intake
import hub/reply
import hub/shared_conversation
import session_rewind
import sessions
import wisp.{type Request, type Response}

pub type Retried {
  Retried(receipt: sessions.Receipt)
  NothingToRetry
  RetryBusy
}

/// Takes the last exchange back and sends its message again. The same `key`
/// gives the same new message.
pub fn retry(
  context: Context,
  session_id: String,
  sandbox_name: String,
  key: String,
  origin: fn(String) -> Option(message_intake.Private),
) -> Result(Retried, sessions.Refusal) {
  // Nothing is taken back where it cannot be sent again.
  use Nil <- result.try(shared_conversation.refuse(context.database, session_id))
  use undone <- result.try(session_rewind.undo(
    context.database,
    session_id:,
    key:,
  ))
  case undone {
    session_rewind.NothingToUndo -> Ok(NothingToRetry)
    session_rewind.UndoBusy -> Ok(RetryBusy)
    session_rewind.Undone(text) -> {
      let selection = message_intake.Interactive(None)
      let choice =
        message_intake.Choice(
          selection,
          None,
          origin(file_api.without_files(text)),
        )
      let send = context.accept_with_choice
      case send(session_id, key, text, sandbox_name, choice) {
        Ok(receipt) -> Ok(Retried(receipt))
        // A refused message must not cost the person the exchange.
        Error(reason) -> {
          let restored =
            session_rewind.restore(context.database, session_id:, key:)
          use Nil <- result.try(restored)
          Error(reason)
        }
      }
    }
  }
}

/// The answer carries the text and the files that were taken back, to edit and
/// send again.
pub fn undo_api(
  request: Request,
  context: Context,
  session_id: String,
) -> Response {
  use key <- with_key(request)
  use <- shared_conversation.guard(context.database, session_id)
  case session_rewind.undo(context.database, session_id:, key:) {
    Ok(session_rewind.Undone(text)) ->
      case file_api.attached(context, session_id, text) {
        Ok(files) -> {
          let file = fn(file) { json.object(file_api.fields(file)) }
          reply.ok(
            [
              #("text", json.string(file_api.without_files(text))),
              #("files", json.array(files, file)),
            ],
            200,
          )
        }
        Error(refusal) -> file_api.refused(refusal)
      }
    Ok(session_rewind.NothingToUndo) -> reply.problem("nothing_to_undo", 409)
    Ok(session_rewind.UndoBusy) -> reply.problem("turn_running", 409)
    Error(refusal) -> reply.refuse(refusal)
  }
}

pub fn retry_api(
  request: Request,
  context: Context,
  session_id: String,
  sandbox_name: String,
  own: Option(#(String, String)),
) -> Response {
  use key <- with_key(request)
  let origin = fn(text) {
    option.map(own, fn(p) {
      message_intake.Private(p.0, p.1, text, first_party: False)
    })
  }
  case retry(context, session_id, sandbox_name, key, origin) {
    Ok(Retried(sessions.Accepted(sequence:))) ->
      receipt(sequence, reply.Applied)
    Ok(Retried(sessions.Replayed(sequence:))) ->
      receipt(sequence, reply.Replayed)
    Ok(NothingToRetry) -> reply.problem("nothing_to_undo", 409)
    Ok(RetryBusy) -> reply.problem("turn_running", 409)
    Error(refusal) -> reply.refuse(refusal)
  }
}

pub fn compact_api(context: Context, session_id: String) -> Response {
  use <- shared_conversation.guard(context.database, session_id)
  case session_rewind.compact(context.database, session_id:) {
    Ok(session_rewind.CompactionAsked) -> reply.ok([], 202)
    Ok(session_rewind.NothingToCompact) ->
      reply.problem("nothing_to_compact", 409)
    Ok(session_rewind.CompactionBusy) -> reply.problem("turn_running", 409)
    Error(refusal) -> reply.refuse(refusal)
  }
}

fn with_key(request: Request, next: fn(String) -> Response) -> Response {
  case request.get_header(request, "idempotency-key") {
    Ok(key) if key != "" -> next(key)
    Ok(_) | Error(Nil) -> reply.refuse(sessions.InvalidRequestKey)
  }
}

fn receipt(sequence: Int, effect: reply.Effect) -> Response {
  reply.ok([#("sequence", json.int(sequence)), reply.replayed(effect)], 202)
}
