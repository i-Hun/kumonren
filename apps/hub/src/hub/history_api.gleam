//// Routes of the history of a turn. The engine writes every step here before
//// it acts on it, reads the steps back after a crash, and gets the working copy
//// of the model before each request. The engine itself keeps nothing.

import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import history
import hub/answer
import hub/context.{type Context}
import hub/history_wire
import hub/replay/input
import hub/reply
import hub/turn_access.{require_key, require_running, require_turn}
import identity
import models
import pog
import sessions
import storage
import wisp.{type Request, type Response}

/// A tool result over a quarter of the model input is shortened in the working
/// copy, so two of them and the task still fit.
const result_share = 4

/// Room for what the engine writes around a part of a result.
const part_room = 256

/// A smaller input holds no message and no summary.
const input_tokens_minimum = 8

pub type NotRecorded {
  ClaimRefused(sessions.Refusal)
  EventRefused(history.Refusal)
}

/// A poll is a snapshot, not a receipt. It neither renews nor consumes.
pub fn steering(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use grant <- require_turn(request, context, turn_id)
  use _ <- require_key(request)
  let read = {
    use tx <- storage.transaction(context.db, on_failure: unavailable)
    use inbox <- result.try(
      sessions.lock_claim(tx, turn_id, grant.claim_number)
      |> result.map_error(ClaimRefused),
    )
    use messages <- result.try(inbox.pending() |> result.map_error(unavailable))
    use <- bool.guard(messages == [] || grant.claim_number == 1, Ok(messages))
    // A previous engine may have paid for model-N but died before journaling
    // it. Replay its unchanged input first, then steer the recovered reply.
    use count <- result.try(
      history.reply_count(tx, turn_id) |> result.map_error(unavailable),
    )
    let key = turn_id <> "/model-" <> int.to_string(count + 1)
    use saved <- result.map(
      models.has_answer(tx, key) |> result.map_error(unavailable),
    )
    case saved {
      True -> []
      False -> messages
    }
  }
  case read {
    Error(ClaimRefused(reason)) -> reply.refuse(reason)
    Error(EventRefused(reason)) -> refuse(reason)
    Ok(messages) -> {
      let items =
        json.array(messages, fn(message) {
          json.object([
            #("sequence", json.int(message.0)),
            #("text", json.string(message.1)),
          ])
        })
      reply.ok([#("messages", items)], 200)
    }
  }
}

/// Adds the events of the list, all or none.
pub fn record(request: Request, context: Context, turn_id: String) -> Response {
  use grant <- require_turn(request, context, turn_id)
  use key <- require_key(request)
  use body <- wisp.require_json(request)
  let decoder = {
    use #(events, corrections) <- decode.then(history_wire.batch_decoder())
    use replay <- decode.optional_field(
      "replay",
      None,
      input.metadata(grant.model, grant.agent, context.reports),
    )
    decode.success(#(events, replay, corrections))
  }
  case decode.run(body, decoder) {
    Error(_) | Ok(#([], _, _)) -> reply.problem("invalid_body", 422)
    Ok(#(events, replay, corrections)) ->
      store(context, grant, key, events, replay, corrections, "recorded")
  }
}

/// The model changes how it sees one result. The history keeps the result.
pub fn edit_result(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use grant <- require_turn(request, context, turn_id)
  use key <- require_key(request)
  use body <- wisp.require_json(request)
  case decode.run(body, history_wire.edit_decoder()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(event) -> store(context, grant, key, [event], None, [], "edited")
  }
}

/// The claim is checked under the lock of the turn and the events are written
/// in the same transaction: an engine that lost the turn writes nothing, not
/// even when it loses it between the check and the write.
fn store(
  context: Context,
  grant: identity.Grant,
  request_key: String,
  events: List(history.Event),
  replay: Option(String),
  corrections: List(#(Int, String)),
  done: String,
) -> Response {
  use tx, inbox <- with_claim(context, grant, fn(_) {
    reply.ok([#("state", json.string(done))], 200)
  })
  let turn_id = grant.turn_id
  case events {
    [history.Compacted(history.Summarized(through, text))] if through < 0 -> {
      // Only the paid route can create the receipt. An echo never publishes.
      use saved <- result.try(summary_receipt(tx, turn_id, request_key))
      let sequence = 0 - through
      case saved {
        Some(#(cut, body)) if cut == sequence && body == text -> Ok(Nil)
        Some(_) -> Error(EventRefused(history.RequestKeyReused))
        None -> Error(EventRefused(history.UnsafeCut))
      }
    }
    _ -> {
      use saved <- result.try(
        sessions.find_summary(tx, turn_id, request_key)
        |> result.map_error(unavailable),
      )
      use <- bool.guard(
        saved != None,
        Error(EventRefused(history.RequestKeyReused)),
      )
      use batch <- result.try(
        history.record_batch(tx, turn_id:, request_key:, events:, replay:)
        |> result.map_error(EventRefused),
      )
      use matches <- result.try(
        inbox.acknowledge(request_key, corrections, batch == history.Replayed)
        |> result.map_error(unavailable),
      )
      case matches {
        True -> Ok(Nil)
        False -> Error(EventRefused(history.RequestKeyReused))
      }
    }
  }
}

pub fn summary_receipt(tx: pog.Connection, turn_id: String, key: String) {
  use taken <- result.try(
    history.has_batch(tx, turn_id, key) |> result.map_error(unavailable),
  )
  use <- bool.guard(taken, Error(EventRefused(history.RequestKeyReused)))
  sessions.find_summary(tx, turn_id, key) |> result.map_error(unavailable)
}

/// All journal and summary writers take these same locks. `then` runs only
/// after commit, so it can safely make a paid call.
pub fn with_claim(
  context: Context,
  grant: identity.Grant,
  then: fn(a) -> Response,
  work: fn(pog.Connection, sessions.Inbox) -> Result(a, NotRecorded),
) -> Response {
  let written = {
    use tx <- storage.transaction(context.db, on_failure: unavailable)
    use inbox <- result.try(
      sessions.hold_claim(
        tx,
        turn_id: grant.turn_id,
        claim_number: grant.claim_number,
        lease_seconds: context.claim_seconds,
      )
      |> result.map_error(ClaimRefused),
    )
    work(tx, inbox)
  }
  case written {
    Ok(value) -> then(value)
    Error(ClaimRefused(refusal)) -> reply.refuse(refusal)
    Error(EventRefused(refusal)) -> refuse(refusal)
  }
}

fn unavailable(failure: storage.Failure) -> NotRecorded {
  EventRefused(case failure {
    storage.Unavailable -> history.TryAgain
    storage.Constraint(name:) -> history.Failed("constraint " <> name)
    storage.Defect(detail:) -> history.Failed(detail)
  })
}

/// The journal of the turn for an engine that starts or continues it.
pub fn read(request: Request, context: Context, turn_id: String) -> Response {
  use events <- events(request, context, turn_id)
  reply.ok([#("entries", history_wire.journal(events))], 200)
}

pub fn list_results(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use events <- events(request, context, turn_id)
  reply.ok([#("results", history_wire.results(events))], 200)
}

fn events(
  request: Request,
  context: Context,
  turn_id: String,
  next: fn(List(history.Recorded)) -> Response,
) -> Response {
  use _ <- require_key(request)
  use _ <- require_running(request, context, turn_id)
  case history.read_history(context.history, turn_id:) {
    Ok(events) -> next(events)
    Error(refusal) -> refuse(refusal)
  }
}

/// What the next model request may hold, or what to summarise before it.
/// `tools_bytes` is the size of the tools that the engine sends beside it.
pub fn prepare(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use _ <- require_turn(request, context, turn_id)
  use _ <- require_key(request)
  use body <- wisp.require_json(request)
  use _ <- require_running(request, context, turn_id)
  case decode.run(body, decode.at(["tools_bytes"], decode.int)) {
    Ok(tools_bytes) if tools_bytes >= 0 -> {
      let input_tokens = context.input_tokens - tools_bytes
      use <- bool.lazy_guard(input_tokens < input_tokens_minimum, fn() {
        too_large(tools_bytes, context.input_tokens)
      })
      case plan(context, turn_id, tools_bytes) {
        Ok(prepared) -> working_copy(prepared)
        Error(refusal) -> refuse(refusal)
      }
    }
    Ok(_) | Error(_) -> reply.problem("invalid_body", 422)
  }
}

/// Both /context and the paid summary request use the same planner. Under
/// a claim lock both stores must read through the transaction connection.
pub fn plan(context: Context, turn_id: String, tools_bytes: Int) {
  use prior <- result.try(
    sessions.prior_exchanges(context.db, turn_id)
    |> result.map_error(fn(failure) {
      case failure {
        storage.Unavailable -> history.TryAgain
        storage.Constraint(name) -> history.Failed("conversation: " <> name)
        storage.Defect(detail) -> history.Failed("conversation: " <> detail)
      }
    }),
  )
  let exchanges =
    list.map(prior.exchanges, fn(exchange) {
      let #(sequence, question, stored) = exchange
      // A comparison is itself structured content with checked citations.
      let text = case answer.personal(stored) {
        Ok(text) -> text
        Error(Nil) -> stored
      }
      #(sequence, question, text)
    })
  history.prepare_context(
    context.history,
    turn_id:,
    summary: prior.summary,
    exchanges:,
    input_tokens: context.input_tokens - tools_bytes,
    result_bytes: result_bytes(context),
  )
}

fn result_bytes(context: Context) -> Int {
  context.input_tokens / result_share
}

fn working_copy(prepared: history.Context) -> Response {
  case prepared {
    history.Ready(messages:, ..) ->
      reply.ok(
        [
          #("state", json.string("ready")),
          #("messages", history_wire.messages(messages)),
        ],
        200,
      )
    history.Summarize(through:, source:, summary_tokens:, summary_bytes:) ->
      reply.ok(
        [
          #("state", json.string("summarize")),
          #("through", json.int(through)),
          #("source", history_wire.messages(source)),
          #("summary_tokens", json.int(summary_tokens)),
          #("summary_bytes", json.int(summary_bytes)),
        ],
        200,
      )
    history.TooLarge(tokens:, limit:) -> too_large(tokens, limit)
  }
}

fn too_large(tokens: Int, limit: Int) -> Response {
  wisp.log_warning(
    "context too large: "
    <> int.to_string(tokens)
    <> " of "
    <> int.to_string(limit),
  )
  reply.problem("context_too_large", 409)
}

/// A part of a result in full, whatever the working copy shows of it.
pub fn read_result(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use _ <- require_turn(request, context, turn_id)
  use _ <- require_key(request)
  use body <- wisp.require_json(request)
  use _ <- require_running(request, context, turn_id)
  let decoder = {
    use result <- decode.field("result", decode.int)
    use offset <- decode.field("offset", decode.int)
    decode.success(#(result, offset))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(result, offset)) -> {
      let bytes = result_bytes(context) - part_room
      case
        history.read_result(context.history, turn_id:, result:, offset:, bytes:)
      {
        Error(refusal) -> refuse(refusal)
        Ok(history.Part(content:, next:, total_bytes:)) ->
          reply.ok(
            [
              #("content", json.string(content)),
              #("next", json.nullable(next, json.int)),
              #("total_bytes", json.int(total_bytes)),
            ],
            200,
          )
      }
    }
  }
}

fn refuse(refusal: history.Refusal) -> Response {
  case refusal {
    history.InvalidRequestKey -> reply.problem("invalid_idempotency_key", 422)
    history.InvalidToolCall -> reply.problem("invalid_tool_call", 422)
    history.EmptySummary -> reply.problem("empty_summary", 422)
    history.InvalidNumber -> reply.problem("invalid_number", 422)
    history.EventTooLarge(..) -> reply.problem("event_too_large", 422)
    history.RequestKeyReused -> reply.problem("idempotency_key_reused", 409)
    history.CallsOpen -> reply.problem("calls_open", 409)
    history.UnknownCall -> reply.problem("unknown_call", 409)
    history.CallStartedBefore -> reply.problem("call_started_before", 409)
    history.CallNotStarted -> reply.problem("call_not_started", 409)
    history.UnsafeCut -> reply.problem("unsafe_cut", 409)
    history.UnknownResult -> reply.problem("unknown_result", 404)
    history.TryAgain -> reply.problem("try_again", 503)
    history.Failed(detail:) -> reply.defect("history: " <> detail)
    history.NullCharacter -> reply.problem("null_character", 422)
    // The id comes from a verified token, and no route takes a part of a text.
    history.InvalidTurnId | history.EmptyText ->
      reply.defect("history: " <> string.inspect(refusal))
  }
}
