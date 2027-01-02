//// The turn journal, steering and the model's working copy.

import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import history
import hub/compaction
import hub/context.{type Context}
import hub/context_plan
import hub/context_retry
import hub/history_wire
import hub/model_choice
import hub/replay/input
import hub/reply
import hub/split_delivery
import hub/split_guard
import hub/split_inbox
import hub/stalls
import hub/status_line
import hub/turn_access
import hub/working_copy
import identity
import pog
import sessions
import storage
import wisp.{type Request, type Response}

/// Room for what the engine writes around a part of a result.
const part_room = 256

/// A smaller input holds no message and no summary.
const input_tokens_minimum = 8

/// Why nothing was written: a lost turn, or events the history refused.
pub type NotRecorded {
  ClaimRefused(sessions.Refusal)
  EventRefused(history.Refusal)
}

/// A poll protects messages until recording or rerouting without acknowledging them.
pub fn steering(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use grant <- turn_access.require_turn_or_shared(request, context, turn_id)
  use _ <- turn_access.require_key(request)
  use _ <- turn_access.require_person(context, grant)
  use allowance <- allowed(context, grant)
  poll(context, grant, allowance.turn_id, False)
}

fn poll(
  context: Context,
  grant: identity.Grant,
  billed: String,
  missed: Bool,
) -> Response {
  use <- split_inbox.refresh(context, grant, missed)
  let read = {
    use tx <- storage.transaction(context.database, on_failure: unavailable)
    let identity.Grant(session_id:, turn_id:, claim_number:, ..) = grant
    let lock = fn() {
      sessions.lock_claim(tx, session_id, turn_id, claim_number)
      |> result.map_error(ClaimRefused)
    }
    use inbox <- result.try(lock())
    use status <- result.try(
      split_delivery.check(tx, turn_id) |> result.map_error(unavailable),
    )
    use <- bool.guard(status == split_delivery.Missing, Ok(None))
    // Recheck the lease if we could have waited for an executor.
    use inbox <- result.try(case status == split_delivery.Current {
      True -> lock()
      False -> Ok(inbox)
    })
    split_inbox.offer(tx, inbox, billed, turn_id)
    |> result.map_error(EventRefused)
    |> result.map(Some)
  }
  case read {
    Error(ClaimRefused(reason)) -> reply.refuse(reason)
    Error(EventRefused(reason)) -> refuse(reason)
    Ok(None) -> poll(context, grant, billed, True)
    Ok(Some(messages)) -> {
      use <- split_inbox.release(context, grant, messages)
      reply.ok([#("messages", history_wire.corrections(messages))], 200)
    }
  }
}

/// Atomically record events and acknowledge corrections.
pub fn record(request: Request, context: Context, turn_id: String) -> Response {
  use grant <- turn_access.require_turn_or_shared(request, context, turn_id)
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  let decoder = {
    use #(events, corrections) <- decode.then(history_wire.batch_decoder())
    use replay <- decode.optional_field(
      "replay",
      None,
      input.metadata(grant.model, grant.agent, context.reports, grant.tools),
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
  use grant <- turn_access.require_turn_or_shared(request, context, turn_id)
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  case decode.run(body, history_wire.edit_decoder()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(event) -> store(context, grant, key, [event], None, [], "edited")
  }
}

/// Check the claim, journal the batch and acknowledge corrections atomically.
fn store(
  context: Context,
  grant: identity.Grant,
  request_key: String,
  events: List(history.Event),
  replay: Option(String),
  corrections: List(#(Int, String)),
  done: String,
) -> Response {
  use _ <- turn_access.require_person(context, grant)
  use transaction, inbox <- with_claim(context, grant, fn(_) {
    reply.ok([#("state", json.string(done))], 200)
  })
  let turn_id = grant.turn_id
  case events {
    [history.Compacted(history.Summarized(through, text))] if through < 0 -> {
      // Only the paid route can create the receipt. An echo never publishes.
      use saved <- result.try(summary_receipt(transaction, turn_id, request_key))
      let sequence = 0 - through
      case saved {
        Some(#(cut, body)) if cut == sequence && body == text -> Ok(Nil)
        Some(_) -> Error(EventRefused(history.RequestKeyReused))
        None -> Error(EventRefused(history.UnsafeCut))
      }
    }
    [history.Compacted(history.Summarized(through, text))] ->
      echo_summary(transaction, turn_id, request_key, through, text)
    _ -> {
      use <- bool.guard(
        list.any(events, history_wire.is_summary),
        Error(EventRefused(history.UnsafeCut)),
      )
      use batch <- result.try(
        history.record_batch(
          transaction,
          turn_id:,
          request_key:,
          events:,
          replay:,
        )
        |> result.map_error(EventRefused),
      )
      use acknowledgement <- result.try(
        inbox.acknowledge(request_key, corrections, case batch {
          history.Written -> sessions.first_write
          history.Replayed -> sessions.repeated_write
        })
        |> result.map_error(unavailable),
      )
      use <- bool.guard(
        acknowledgement != sessions.acknowledged,
        Error(EventRefused(history.RequestKeyReused)),
      )
      stalls.written(transaction, turn_id, request_key, events, batch)
      |> result.map_error(EventRefused)
    }
  }
}

fn echo_summary(
  transaction: pog.Connection,
  id: String,
  key: String,
  cut: Int,
  text: String,
) -> Result(Nil, NotRecorded) {
  use <- bool.guard(
    key != "summary-" <> int.to_string(cut),
    Error(EventRefused(history.UnsafeCut)),
  )
  use rows <- result.try(
    history.read_reported(transaction, id) |> result.map_error(EventRefused),
  )
  case history_wire.has_receipt(rows, cut, text) {
    True -> Ok(Nil)
    False -> Error(EventRefused(history.UnsafeCut))
  }
}

/// The summary that this key has written already. A key that belongs to a batch
/// of events is refused.
pub fn summary_receipt(
  transaction: pog.Connection,
  turn_id: String,
  key: String,
) -> Result(Option(#(Int, String)), NotRecorded) {
  use taken <- result.try(
    history.has_batch(transaction, turn_id, key)
    |> result.map_error(unavailable),
  )
  use <- bool.guard(taken, Error(EventRefused(history.RequestKeyReused)))
  sessions.find_summary(transaction, turn_id, key)
  |> result.map_error(unavailable)
}

/// Journal and summary writers use the same locks. `then` runs after commit.
pub fn with_claim(
  context: Context,
  grant: identity.Grant,
  then: fn(a) -> Response,
  work: fn(pog.Connection, sessions.Inbox) -> Result(a, NotRecorded),
) -> Response {
  let written = {
    use transaction <- storage.transaction(
      context.database,
      on_failure: unavailable,
    )
    use inbox <- result.try(
      sessions.hold_claim(
        transaction,
        session_id: grant.session_id,
        turn_id: grant.turn_id,
        claim_number: grant.claim_number,
        lease_seconds: context.claim_seconds,
      )
      |> result.map_error(ClaimRefused),
    )
    work(transaction, inbox)
  }
  case written {
    Ok(value) -> then(value)
    Error(ClaimRefused(refusal)) -> reply.refuse(refusal)
    Error(EventRefused(refusal)) -> refuse(refusal)
  }
}

fn unavailable(failure: storage.Failure) -> NotRecorded {
  EventRefused(context_plan.refusal(failure))
}

/// Plan the next request after reserving `tools_bytes` for its tools.
pub fn prepare(
  request: Request,
  catalogue: Context,
  turn_id: String,
) -> Response {
  use _ <- turn_access.require_turn_or_shared(request, catalogue, turn_id)
  use _ <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_running_or_shared(
    request,
    catalogue,
    turn_id,
  )
  use context <- model_choice.require(catalogue, grant)
  case decode.run(body, decode.at(["tools_bytes"], decode.int)) {
    Ok(tools_bytes) if tools_bytes >= 0 -> {
      let input_tokens =
        context.input_tokens - history.weigh_tools(tools_bytes, None)
      use <- bool.lazy_guard(input_tokens < input_tokens_minimum, fn() {
        working_copy.too_large(tools_bytes, context.input_tokens)
      })
      use allowance <- allowed(context, grant)
      planned(catalogue, context, grant, allowance, tools_bytes)
    }
    Ok(_) | Error(_) -> reply.problem("invalid_body", 422)
  }
}

fn allowed(
  context: Context,
  grant: identity.Grant,
  next: fn(split_guard.Allowance) -> Response,
) -> Response {
  case split_guard.allowance(context, grant.session_id, grant.turn_id) {
    Ok(allowance) -> next(allowance)
    Error(split_guard.Unread) -> reply.problem("try_again", 503)
  }
}

fn planned(
  catalogue: Context,
  context: Context,
  grant: identity.Grant,
  allowance: split_guard.Allowance,
  tools_bytes: Int,
) -> Response {
  use plan <- compaction.plan(
    catalogue,
    context,
    grant,
    tools_bytes,
    allowance.turn_id,
  )
  case plan {
    Ok(#(prepared, limit, retry)) -> {
      use <- bool.lazy_guard(retry.stage == context_retry.Exhausted, fn() {
        reply.problem("context_too_large", 409)
      })
      case
        status_line.add(
          context,
          grant.turn_id,
          allowance,
          prepared,
          limit,
          retry.round,
        )
      {
        Ok(lined) -> working_copy.response(lined, retry.round, prepared)
        Error(failure) -> refuse(context_plan.refusal(failure))
      }
    }
    Error(refusal) -> refuse(refusal)
  }
}

/// One part of a result in full, whatever the working copy shows of it.
pub fn read_result(
  request: Request,
  context: Context,
  turn_id: String,
) -> Response {
  use _ <- turn_access.require_turn_or_shared(request, context, turn_id)
  use _ <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_running_or_shared(request, context, turn_id)
  use context <- model_choice.require(context, grant)
  let decoder = {
    use result <- decode.field("result", decode.int)
    use offset <- decode.field("offset", decode.int)
    decode.success(#(result, offset))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(result, offset)) -> {
      let bytes = context_plan.result_bytes(context) - part_room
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

pub fn refuse(refusal: history.Refusal) -> Response {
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
