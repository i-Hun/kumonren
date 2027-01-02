//// A positive cut belongs only to this turn. The engine echoes a receipt;
//// only the hub can write it, after rechecking the plan under the claim.

import audit
import gleam/bool
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import history
import hub/compaction
import hub/context.{type Context, Context}
import hub/context_plan
import hub/context_retry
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
import turn_progress
import usage
import wisp.{type Response}

type Order {
  Order(
    grant: identity.Grant,
    target: compaction.Target,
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
    tokens: Int,
    bytes: Int,
    evidence: String,
    sequence: Int,
    warm: Option(handoff.Request),
  )
}

pub type Ask =
  fn(String, String, models.Route, fn(String) -> Response) -> Response

pub fn run(
  context: Context,
  target: compaction.Target,
  grant: identity.Grant,
  key: String,
  input: String,
  ask: Ask,
) -> Response {
  case handoff.tools(input) {
    Error(_) -> reply.problem("invalid_input", 422)
    Ok(tools) -> {
      use allowance <- allowed(context, grant)
      let route = target.route
      let receipt =
        "handoff:" <> models.request_digest(route, key <> ":" <> input)
      let order = Order(grant, target, key, input, tools, receipt, allowance)
      let ready = fn(plan) {
        case plan {
          Saved(text) -> respond(text)
          Pay(work) -> {
            let scope = receipt <> ":" <> int.to_string(work.sequence)
            let fallback = fn() {
              // Stop, a new reservation or a journal change during a bad
              // warm answer must not buy a second answer.
              use _ <- turn_access.require_person(context, grant)
              use <- unchanged(context, order, work)
              let body = case target.summary_input {
                None -> input
                Some(_) ->
                  compaction.turn_input(work.source, work.tokens, route)
              }
              use output <- ask(key, body, models.scoped(route, scope, 0))
              case handoff.content(output) {
                Ok(text) ->
                  publish(
                    context,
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
                  Ok(text) -> publish(context, order, work, text)
                  Error(_) -> fallback()
                }
              }
            }
          }
        }
      }
      use transaction, _ <- history_api.with_claim(context, grant, ready)
      prepare(context, transaction, order)
    }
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
  context: Context,
  transaction: pog.Connection,
  order: Order,
) -> Result(Plan, NotRecorded) {
  let id = order.grant.turn_id
  let locked =
    Context(
      ..context,
      database: transaction,
      history: history.postgres(transaction),
    )
  use rows <- result.try(
    history.read_reported(transaction, id, None)
    |> result.map_error(EventRefused),
  )
  use taken <- result.try(
    history.has_batch(transaction, id, order.key)
    |> result.map_error(unavailable),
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
  use #(plan, _, retry) <- result.try(
    context_plan.plan_with_limit(
      locked,
      id,
      bytes,
      order.allowance.turn_id,
      order.target.summary_input,
    )
    |> result.map_error(EventRefused),
  )
  let unsafe = Error(EventRefused(history.UnsafeCut))
  case plan {
    history.Summarize(through, source, tokens, size) if through > 0 -> {
      use <- bool.guard(
        order.key != "summary-" <> int.to_string(through)
          || handoff.cold(source, tokens, order.tools) != order.input,
        unsafe,
      )
      use <- bool.guard(
        retry.stage == context_retry.Reserved
          || retry.stage == context_retry.Exhausted,
        unsafe,
      )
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
        usage.has_reservation(transaction, id <> "/" <> warm_key(through))
        |> result.map_error(unavailable),
      )
      use selected <- result.try(
        usage.has_reservation(transaction, id <> "/" <> order.key)
        |> result.map_error(unavailable),
      )
      // A restart cannot upgrade an already purchased cold summary.
      // A warm handoff extends the prompt. After an overflow use only the
      // selected slice, not another copy of the oversized prefix.
      use warm <- result.try(
        case
          order.target.summary_input != None
          || retry.round > 0
          || { selected && !sent }
        {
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
        },
      )
      // Another owner of the turn, whose tools read differently, cannot extend
      // the prompt of the handoff that was sent. It pays for the slice alone.
      use bound <- result.try(case warm, sent {
        None, True ->
          audit.reserved_by_claim(
            transaction,
            id,
            order.allowance.turn_id,
            id <> "/" <> warm_key(through),
          )
          |> result.map_error(unavailable)
        _, _ -> Ok(False)
      })
      use <- bool.guard(bound, unsafe)
      let words = case warm {
        None -> []
        Some(_) -> user_words(events, through)
      }
      Ok(
        Pay(Work(
          through,
          source,
          words,
          tokens,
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
      history.Said(history.User(text)) ->
        case history.own_words(text) {
          "" -> list.Continue(words)
          own -> list.Continue([own, ..words])
        }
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
  context: Context,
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
  use transaction, _ <- history_api.with_claim(context, order.grant, ready)
  prepare(context, transaction, order)
}

fn publish(
  context: Context,
  order: Order,
  work: Work,
  text: String,
) -> Response {
  use <- bool.lazy_guard(
    string.trim(text) == "" || history.escaped_bytes(text) > work.bytes,
    fn() { reply.problem("invalid_reply", 422) },
  )
  let summary = text <> work.evidence
  use _ <- turn_access.require_person(context, order.grant)
  use transaction, _ <- history_api.with_claim(context, order.grant, respond)
  use current <- result.try(prepare(context, transaction, order))
  case current {
    Saved(saved) if saved == summary -> Ok(saved)
    Pay(current) if current == work -> {
      use batch <- result.try(
        history.record_batch(
          transaction,
          turn_id: order.grant.turn_id,
          request_key: order.key,
          events: [history.Compacted(history.Summarized(work.through, summary))],
          replay: Some(order.receipt),
        )
        |> result.map_error(EventRefused),
      )
      use <- bool.guard(batch == history.Replayed, Ok(summary))
      turn_progress.advance(transaction, order.grant.turn_id, "summary", 0)
      |> result.map_error(unavailable)
      |> result.replace(summary)
    }
    Saved(_) | Pay(_) -> Error(EventRefused(history.UnsafeCut))
  }
}
