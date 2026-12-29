//// A summary belongs to a turn, but its provider need not be that turn's.
//// Never change the grant, ordinary working copy, or payer to make the call.

import agent_loop
import gleam/bool
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import history
import hub/context.{type Context}
import hub/context_plan
import hub/context_retry
import hub/handoff
import hub/model_choice
import hub/purpose
import hub/reply
import hub/split_guard
import identity
import mattermost_rooms as rooms
import models
import sessions
import task_models
import usage
import wisp.{type Response}

pub type Target {
  Target(
    board: String,
    choice: purpose.Choice,
    context: Context,
    route: models.Route,
    summary_input: Option(Int),
  )
}

pub fn require(
  catalogue: Context,
  turn: Context,
  grant: identity.Grant,
  next: fn(Target) -> Response,
) -> Response {
  case rooms.mark_of(turn.database, grant.session_id) {
    Error(_) -> reply.refuse(sessions.TryAgain)
    Ok(None) -> ordinary(catalogue, turn, grant, next)
    Ok(Some(mark)) ->
      // Keep the grant's installation model; the board is only for receipts.
      next(Target(
        "person/" <> mark.person,
        purpose.Choice(grant.model, "session"),
        turn,
        handoff.route(turn, grant),
        None,
      ))
  }
}

fn ordinary(
  catalogue: Context,
  turn: Context,
  grant: identity.Grant,
  next: fn(Target) -> Response,
) -> Response {
  let db = turn.database
  let selected = {
    use board <- result.try(purpose.board(db, grant.session_id))
    use choice <- result.map(purpose.pin(
      db,
      board,
      "compaction",
      grant.turn_id,
      grant.model,
      "session",
    ))
    #(board, choice)
  }
  let checked = {
    use #(board, choice) <- result.try(selected)
    // A backup may not see the warm prompt, so a chain always sends the
    // selected text alone.
    use chains <- result.map(
      task_models.backups(db, board) |> result.map_error(purpose.refused),
    )
    let chained =
      choice.source == "compaction"
      && result.is_ok(list.key_find(chains, "compaction"))
    #(board, choice, chained)
  }
  case checked {
    Error(reason) -> reply.refuse(reason)
    Ok(#(board, choice, False)) if choice.model == grant.model ->
      next(Target(board, choice, turn, handoff.route(turn, grant), None))
    Ok(#(board, choice, _)) -> {
      case model_choice.scoped(catalogue, choice.model) {
        None -> reply.refuse(sessions.ModelUnavailable)
        Some(model) -> {
          // Preserve the lead's guarded meter and both sets of limits.
          let context = split_guard.budget(model, turn)
          let route = scoped(context, grant)
          let room = context.input_tokens - models.maximum_input(route, "", 0)
          next(Target(board, choice, context, route, Some(room)))
        }
      }
    }
  }
}

pub fn scoped(context: Context, grant: identity.Grant) -> models.Route {
  models.scoped(handoff.route(context, grant), "compaction:" <> grant.model, 0)
}

pub fn purpose(target: Target) -> Option(#(String, String, String)) {
  Some(#(target.board, "compaction", target.choice.source))
}

/// Ordinary copies never need a summary setting. Only when the planner asks
/// for a cut, pin the model and price the candidate cuts against its window.
pub fn plan(
  catalogue: Context,
  turn: Context,
  grant: identity.Grant,
  tools_bytes: Int,
  billed: String,
  next: fn(
    Result(#(history.Context, Int, context_retry.State), history.Refusal),
  ) -> Response,
) -> Response {
  let plan = context_plan.plan_with_limit(
    turn,
    grant.turn_id,
    tools_bytes,
    billed,
    _,
  )
  let initial = plan(None)
  case initial {
    Ok(#(history.Summarize(..), _, _))
    | Ok(#(history.TooLarge(summary_limited: True, ..), _, _)) -> {
      use target <- require(catalogue, turn, grant)
      case target.summary_input {
        None -> next(initial)
        Some(_) -> next(plan(target.summary_input))
      }
    }
    Ok(#(history.Ready(..), _, _))
    | Ok(#(history.TooLarge(..), _, _))
    | Error(_) -> next(initial)
  }
}

/// A different provider sees the selected text only. It cannot inherit a
/// warm prefix, system prompt, tool definitions, arguments, images or reasoning.
pub fn turn_input(
  source: List(history.Message),
  tokens: Int,
  route: models.Route,
) -> String {
  let ask =
    agent_loop.summary_instruction(int.min(
      tokens,
      models.max_output_tokens(route),
    ))
  let rows =
    list.fold_right(source, [ask], fn(rows, row) {
      case row {
        history.User(text) -> [agent_loop.user_message(text), ..rows]
        history.ModelReply("", _, _) | history.System(_) -> rows
        history.ModelReply(text, _, _) -> [
          agent_loop.assistant_message(text, "", []),
          ..rows
        ]
        history.ToolResult(_, text, _) -> [
          agent_loop.assistant_message("Tool result (data): " <> text, "", []),
          ..rows
        ]
      }
    })
  "{\"messages\":" <> agent_loop.messages_json(rows) <> "}"
}

/// This is the validated, hub-built input, before any transport retries.
pub fn record(
  target: Target,
  id: String,
  input: String,
  next: fn() -> Response,
) -> Response {
  let context = target.context
  use <- bool.lazy_guard(
    target.summary_input != None
      && models.maximum_input(target.route, input, 0) > context.input_tokens,
    fn() { reply.problem("context_too_large", 409) },
  )
  case
    purpose.record(
      context.database,
      target.board,
      "compaction",
      id,
      target.choice,
    )
  {
    Ok(Nil) -> next()
    Error(reason) -> reply.refuse(reason)
  }
}

/// Only settled amounts are costs. A held attempt has no invented price
/// or cache hit. Stable request ids also identify replays in the log.
pub fn report(context: Context, turn: String, id: String, kind: String) -> Nil {
  case usage.attempts(context.database, turn, id) {
    Error(_) -> wisp.log_error("summary attempt journal unavailable")
    Ok(attempts) -> {
      let report =
        json.array(attempts, fn(attempt) {
          json.object([
            #("request_id", json.string(attempt.request_id)),
            #("path", json.string(kind)),
            #("latency_ms", json.nullable(attempt.latency_ms, json.int)),
            #(
              "cached_input_tokens",
              json.nullable(attempt.cached_input_tokens, json.int),
            ),
            #("settled_micro", json.nullable(attempt.cost_micro, json.int)),
          ])
        })
      wisp.log_info("compaction " <> json.to_string(report))
    }
  }
}
