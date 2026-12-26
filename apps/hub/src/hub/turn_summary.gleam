//// A positive cut belongs only to this turn. The engine echoes a receipt;
//// only the hub can write it, after rechecking the plan under the claim.

import gleam/bool
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import history
import hub/context.{type Context, Context}
import hub/context_plan
import hub/handoff
import hub/history_api.{type NotRecorded, EventRefused}
import hub/reply
import hub/session_summary
import hub/split_guard
import hub/summary_evidence
import hub/turn_access
import identity
import models
import pog
import storage
import usage
import wisp.{type Response}

type Order {
  Order(
    grant: identity.Grant,
    key: String,
    input: String,
    tools: String,
    receipt: String,
    allowance: split_guard.Allowance,
  )
}

type Plan {
  Saved(String)
  Pay(Work)
}

type Work {
  Work(
    through: Int,
    source: List(history.Message),
    user_words: List(String),
    bytes: Int,
    evidence: String,
    sequence: Int,
    warm: Option(handoff.Request),
  )
}

pub type Ask =
  fn(String, String, models.Route, fn(String) -> Response) -> Response

pub fn run(
  ctx: Context,
  grant: identity.Grant,
  key: String,
  input: String,
  ask: Ask,
) -> Response {
  case handoff.tools(input) {
    Error(_) -> reply.problem("invalid_input", 422)
    Ok(tools) -> {
      use allowance <- allowed(ctx, grant)
      let route = handoff.route(ctx, grant)
      let receipt =
        "handoff:" <> models.request_digest(route, key <> ":" <> input)
      let order = Order(grant, key, input, tools, receipt, allowance)
      let ready = fn(plan) {
        case plan {
          Saved(text) -> respond(text)
          Pay(work) -> {
            let scope = receipt <> ":" <> int.to_string(work.sequence)
            let fallback = fn() {
              // Stop, a new reservation or a journal change during a bad
              // warm answer must not buy a second answer.
              use _ <- turn_access.require_person(ctx, grant)
              use <- unchanged(ctx, order, work)
              use output <- ask(key, input, models.scoped(route, scope, 0))
              case handoff.content(output) {
                Ok(text) ->
                  publish(
                    ctx,
                    order,
                    work,
                    session_summary.fit(text, work.bytes),
                  )
                Error(_) -> reply.problem("invalid_reply", 422)
              }
            }
            case work.warm {
              None -> fallback()
              Some(request) -> {
                let warm = models.scoped(route, scope, request.prefix)
                use output <- ask(warm_key(work.through), request.input, warm)
                case
                  handoff.validate(
                    output,
                    work.source,
                    work.user_words,
                    work.bytes,
                  )
                {
                  Ok(text) -> publish(ctx, order, work, text)
                  Error(_) -> fallback()
                }
              }
            }
          }
        }
      }
      use tx, _ <- history_api.with_claim(ctx, grant, ready)
      prepare(ctx, tx, order)
    }
  }
}

fn allowed(
  ctx: Context,
  grant: identity.Grant,
  next: fn(split_guard.Allowance) -> Response,
) -> Response {
  case split_guard.allowance(ctx, grant.session_id, grant.turn_id) {
    Ok(allowance) -> next(allowance)
    Error(split_guard.Unread) -> reply.problem("try_again", 503)
  }
}

fn warm_key(cut: Int) -> String {
  "handoff-" <> int.to_string(cut)
}

fn respond(text: String) -> Response {
  let output =
    json.object([
      #("content", json.string(text)),
      #("tool_calls", json.preprocessed_array([])),
      #("cut", json.bool(False)),
    ])
  reply.ok([#("output", json.string(json.to_string(output)))], 200)
}

fn prepare(
  ctx: Context,
  tx: pog.Connection,
  order: Order,
) -> Result(Plan, NotRecorded) {
  let id = order.grant.turn_id
  let locked = Context(..ctx, db: tx, history: history.postgres(tx))
  use rows <- result.try(
    history.read_reported(tx, id) |> result.map_error(EventRefused),
  )
  use taken <- result.try(
    history.has_batch(tx, id, order.key) |> result.map_error(unavailable),
  )
  use <- bool.lazy_guard(taken, fn() {
    list.find_map(rows, fn(pair) {
      case pair.0.event, pair.1 {
        history.Compacted(history.Summarized(cut, text)), Some(receipt)
          if receipt == order.receipt
        ->
          case order.key == "summary-" <> int.to_string(cut) {
            True -> Ok(Saved(text))
            False -> Error(Nil)
          }
        history.Compacted(history.Summarized(..)), _
        | history.Compacted(history.ResultRemoved(..)), _
        | history.Compacted(history.ResultShortened(..)), _
        | history.Compacted(history.ResultRetold(..)), _
        | history.Said(_), _
        | history.CallStarted(_), _
        | history.CallHeld(_), _
        -> Error(Nil)
      }
    })
    |> result.replace_error(EventRefused(history.RequestKeyReused))
  })
  let bytes = string.code_unit_size(order.tools)
  use plan <- result.try(
    context_plan.plan(locked, id, bytes) |> result.map_error(EventRefused),
  )
  let unsafe = Error(EventRefused(history.UnsafeCut))
  case plan {
    history.Summarize(through, source, tokens, size) if through > 0 -> {
      use <- bool.guard(
        order.key != "summary-" <> int.to_string(through)
          || handoff.cold(source, tokens, order.tools) != order.input,
        unsafe,
      )
      use count <- result.try(
        history.reply_count(tx, id) |> result.map_error(unavailable),
      )
      let next = id <> "/model-" <> int.to_string(count + 1)
      use busy <- result.try(
        usage.has_reservation(tx, next) |> result.map_error(unavailable),
      )
      use <- bool.guard(busy, unsafe)
      let events = list.map(rows, fn(pair) { pair.0 })
      let evidence = summary_evidence.render(rows, through)
      let evidence = case
        evidence != "" && history.escaped_bytes(evidence) + 32 < size
      {
        True -> "\n" <> evidence
        False -> ""
      }
      let room = size - history.escaped_bytes(evidence)
      use sent <- result.try(
        usage.has_reservation(tx, id <> "/" <> warm_key(through))
        |> result.map_error(unavailable),
      )
      use selected <- result.try(
        usage.has_reservation(tx, id <> "/" <> order.key)
        |> result.map_error(unavailable),
      )
      // A restart cannot upgrade an already purchased cold summary.
      use warm <- result.try(case selected && !sent {
        True -> Ok(None)
        False ->
          handoff.build(
            locked,
            order.grant,
            order.allowance,
            events,
            source,
            order.tools,
            room / 4,
          )
          |> result.map_error(EventRefused)
      })
      use <- bool.guard(warm == None && sent, unsafe)
      let words = case warm {
        None -> []
        Some(_) -> user_words(events, through)
      }
      Ok(
        Pay(Work(
          through,
          source,
          words,
          room,
          evidence,
          list.length(rows),
          warm,
        )),
      )
    }
    history.Ready(..) | history.Summarize(..) | history.TooLarge(..) -> unsafe
  }
}

/// The opening stays verbatim. Look through earlier checkpoints to the
/// original journal, never treating a generated retelling as a correction.
fn user_words(events: List(history.Recorded), through: Int) -> List(String) {
  let later =
    list.drop_while(events, fn(row) {
      case row.event {
        history.Said(history.System(_)) | history.Said(history.User(_)) -> True
        history.Said(history.ModelReply(..))
        | history.Said(history.ToolResult(..))
        | history.Compacted(_)
        | history.CallStarted(_)
        | history.CallHeld(_) -> False
      }
    })
  list.fold_until(later, [], fn(words, row) {
    use <- bool.guard(row.sequence > through, list.Stop(words))
    case row.event {
      history.Said(history.User(text)) -> list.Continue([text, ..words])
      history.Said(history.System(_))
      | history.Said(history.ModelReply(..))
      | history.Said(history.ToolResult(..))
      | history.Compacted(_)
      | history.CallStarted(_)
      | history.CallHeld(_) -> list.Continue(words)
    }
  })
}

fn unavailable(reason: storage.Failure) -> NotRecorded {
  EventRefused(context_plan.refusal(reason))
}

fn unchanged(
  ctx: Context,
  order: Order,
  work: Work,
  next: fn() -> Response,
) -> Response {
  let ready = fn(plan) {
    case plan {
      Saved(text) -> respond(text)
      Pay(current) if current == work -> next()
      Pay(_) -> reply.problem("unsafe_cut", 409)
    }
  }
  use tx, _ <- history_api.with_claim(ctx, order.grant, ready)
  prepare(ctx, tx, order)
}

fn publish(ctx: Context, order: Order, work: Work, text: String) -> Response {
  use <- bool.lazy_guard(
    string.trim(text) == "" || history.escaped_bytes(text) > work.bytes,
    fn() { reply.problem("invalid_reply", 422) },
  )
  let summary = text <> work.evidence
  use _ <- turn_access.require_person(ctx, order.grant)
  use tx, _ <- history_api.with_claim(ctx, order.grant, respond)
  use current <- result.try(prepare(ctx, tx, order))
  case current {
    Saved(saved) if saved == summary -> Ok(saved)
    Pay(current) if current == work -> {
      history.record_batch(
        tx,
        turn_id: order.grant.turn_id,
        request_key: order.key,
        events: [history.Compacted(history.Summarized(work.through, summary))],
        replay: Some(order.receipt),
      )
      |> result.map_error(EventRefused)
      |> result.replace(summary)
    }
    Saved(_) | Pay(_) -> Error(EventRefused(history.UnsafeCut))
  }
}
