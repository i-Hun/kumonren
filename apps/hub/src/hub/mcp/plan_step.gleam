//// One call of a plan: it goes when the records of the hub say that
//// the one before it succeeded, with the values of earlier answers in its
//// arguments, and it succeeds when its answer is what the plan expects.

import approval_rules
import approvals
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/approval_target as target
import hub/call_review
import hub/context.{type Context}
import hub/held_call.{type Call, Call}
import hub/mcp/bindings.{type Plan, Plan}
import hub/mcp/caller
import hub/mcp/free_call
import hub/reply
import hub/send_record
import hub/send_reply
import mcp_calls
import mcp_hub
import mcp_plans
import sessions
import storage
import wisp.{type Response}

/// The yes is too old, or it was a no.
const no_yes_text =
  "not sent: this plan has no yes that still counts. Make a new plan of what is left"

/// Runs a call that belongs to a plan. Its arguments are the line of the file.
pub fn run(
  context: Context,
  call: Call,
  binding: Option(Plan),
  recheck: fn(fn() -> Response) -> Response,
  call_once: fn(Call, Plan, Option(String)) -> Response,
  otherwise: fn() -> Response,
) -> Response {
  case bindings.place(call.id) {
    None -> otherwise()
    Some(#(list_id, number)) -> {
      let turn_id = call.grant.turn_id
      use plan <- owner(context, call, list_id, binding, otherwise)
      let text = call.arguments
      let next =
        mcp_plans.next_line(
          context.database,
          turn_id:,
          list_id:,
          number:,
          text:,
        )
      case next, mcp_calls.read_call(text) {
        Error(refusal), _ -> free_call.refused(refusal)
        Ok(mcp_plans.Free), _ -> send_reply.done(no_yes_text)
        Ok(mcp_plans.Stopped(why:)), _ -> send_reply.done("not made: " <> why)
        Ok(mcp_plans.Later), _ -> send_reply.waiting()
        Ok(mcp_plans.Go(..)), Error(_) -> reply.defect("a line without a call")
        Ok(mcp_plans.Go(arguments:, look:)), Ok(#(tool, _)) -> {
          // Different spellings of one number must share the same send record.
          let row = list_id <> "/" <> int.to_string(number)
          let id = case look {
            None | Some(0) -> row
            Some(look) -> row <> "/" <> int.to_string(look)
          }
          let made = Call(..call, id:, tool:, arguments:)
          use response, recorded <- perform(context, made, plan, call_once)
          use <- recheck()
          use look, answer <- answered(recorded, look)
          let answer_is_missing = case answer {
            mcp_plans.NoAnswer(_) -> look == None
            mcp_plans.Answered(_) -> False
          }
          let finished =
            mcp_plans.finish_line(
              context.database,
              turn_id:,
              list_id:,
              number:,
              text:,
              look:,
              answer:,
            )
          case finished {
            Ok(mcp_plans.Done) -> response
            Ok(mcp_plans.Again) -> send_reply.waiting()
            // It says itself what went wrong.
            Ok(mcp_plans.NotAsExpected(_)) if answer_is_missing -> response
            Ok(mcp_plans.NotAsExpected(why:)) ->
              json.object([
                #("error", json.string("the check of the plan failed: " <> why)),
              ])
              |> json.to_string
              |> send_reply.done
            Error(refusal) -> free_call.refused(refusal)
          }
        }
      }
    }
  }
}

/// A step needs its exact list receipt before any saved values are read.
fn owner(
  context: Context,
  call: Call,
  list_id: String,
  binding: Option(Plan),
  otherwise: fn() -> Response,
  next: fn(Plan) -> Response,
) -> Response {
  let id = send_record.request_id(call.grant.turn_id, list_id)
  case binding {
    None -> otherwise()
    Some(plan) if plan.id != id -> send_reply.done(no_yes_text)
    Some(plan) -> {
      use parent <- question(context, id)
      case parent {
        None if !plan.approved -> next(plan)
        Some(parent)
          if plan.approved
          && parent.tool == caller.call_tools
          && parent.state == approvals.Used
        -> {
          let route =
            target.read(parent.arguments)
            |> result.try(target.lookup(_, call.tool))
          use <- bool.guard(
            route != Ok(plan.route),
            send_reply.done(no_yes_text),
          )
          next(plan)
        }
        None | Some(_) -> send_reply.done(no_yes_text)
      }
    }
  }
}

/// Only an approved plan may grant a step its own yes.
pub fn allowed(
  context: Context,
  call: Call,
  plan: Option(Plan),
  tool: mcp_hub.Tool,
  asked: Option(String),
  next: fn(Option(String)) -> Response,
) -> Response {
  case plan {
    None | Some(Plan(approved: False, ..)) -> next(asked)
    Some(Plan(id:, route:, approved: True)) -> {
      use <- bool.lazy_guard(route != target.fingerprint(tool.place), fn() {
        send_reply.done(no_yes_text)
      })
      use <- bool.lazy_guard(asked != None, fn() { next(asked) })
      case tool.mode == mcp_hub.ask {
        True -> grant(context, call, id, route, next)
        False ->
          // Even a free step may depend on an automatic yes for the whole
          // plan. Its own approval lets a person take over if that yes is stale.
          case approval_rules.automatically_answered(context.database, id) {
            Ok(True) -> grant(context, call, id, route, next)
            Ok(False) -> next(asked)
            Error(failure) ->
              reply.approvals_failed(call_review.refusal(failure))
          }
      }
    }
  }
}

/// Stop may pass here: the send locks the claim before it uses the yes.
fn grant(
  context: Context,
  call: Call,
  plan_id: String,
  route: String,
  next: fn(Option(String)) -> Response,
) -> Response {
  let turn_id = call.grant.turn_id
  let id = send_record.request_id(turn_id, call.id)
  let arguments = target.action(call.arguments, route, Some(plan_id))
  let step = #(id, call.tool, arguments)
  let stored = {
    use tx <- storage.transaction(context.database, call_review.refusal)
    use _ <- result.try(
      sessions.lock_claim(
        tx,
        call.grant.session_id,
        turn_id,
        call.grant.claim_number,
      )
      |> result.replace_error(approvals.TryAgain),
    )
    use permitted <- result.try(call_review.plan_automatic(
      context,
      tx,
      call.grant,
      plan_id,
      call.id,
      call.tool,
      arguments,
    ))
    approvals.allow_step(tx, plan_id, turn_id, step, human_only: !permitted)
  }
  case stored {
    Error(refusal) -> held_call.failed(held_call.Stored(refusal))
    Ok(Nil) -> {
      use found <- question(context, id)
      case found {
        Some(question)
          if question.tool == call.tool && question.arguments == arguments
        -> next(Some(arguments))
        None | Some(_) -> send_reply.done(no_yes_text)
      }
    }
  }
}

fn question(
  context: Context,
  id: String,
  next: fn(Option(approvals.Question)) -> Response,
) -> Response {
  case approvals.find_question(context.database, id) {
    Ok(found) -> next(found)
    Error(refusal) -> held_call.failed(held_call.Stored(refusal))
  }
}

type Record {
  NotSent(asked: Option(String))
  Sent(result: Option(String))
}

/// A crash may leave a recorded send without a finished line. Recover it with
/// the same checks as a fresh send, without needing the live server.
fn perform(
  context: Context,
  call: Call,
  plan: Plan,
  call_once: fn(Call, Plan, Option(String)) -> Response,
  next: fn(Response, Option(String)) -> Response,
) -> Response {
  use earlier <- recorded(context, call, plan)
  case earlier {
    Sent(Some(text)) -> next(send_reply.done(text), Some(text))
    Sent(None) -> next(send_reply.unknown(), None)
    NotSent(asked) -> {
      let response = call_once(call, plan, asked)
      use after <- recorded(context, call, plan)
      case after {
        NotSent(_) -> response
        Sent(result) -> next(response, result)
      }
    }
  }
}

/// Neither a refusal nor a successful HTTP response proves that this step was
/// made. Only its own send, with the filled arguments and route, can count.
fn recorded(
  context: Context,
  call: Call,
  plan: Plan,
  next: fn(Record) -> Response,
) -> Response {
  let turn_id = call.grant.turn_id
  let reused = fn() {
    held_call.refuse(context, call, "reused_call_id", held_call.reused_text)
  }
  use asked <- held_call.asked(context, call)
  let matches = case asked {
    None -> True
    Some(arguments) ->
      arguments == target.action(call.arguments, plan.route, Some(plan.id))
  }
  use <- bool.lazy_guard(!matches, reused)
  case approvals.find_send(context.database, turn_id, call.id) {
    Error(refusal) -> held_call.failed(held_call.Stored(refusal))
    Ok(Some(send)) -> {
      let id = send_record.request_id(turn_id, call.id)
      use <- bool.lazy_guard(asked == None || send.request_id != id, reused)
      next(Sent(send.result))
    }
    Ok(None) -> {
      let found =
        mcp_calls.find_call(
          context.database,
          turn_id:,
          call_id: call.id,
          tool: call.tool,
          arguments: call.arguments,
          plan: Some(plan.id),
          route: Some(plan.route),
        )
      case found {
        Ok(mcp_calls.Finished(result:)) -> next(Sent(Some(result)))
        Ok(mcp_calls.Unfinished) -> next(Sent(None))
        Ok(mcp_calls.New) -> next(NotSent(asked))
        Ok(mcp_calls.Reused) | Ok(mcp_calls.TooMany) -> reused()
        Error(refusal) -> free_call.refused(refusal)
      }
    }
  }
}

/// A line that waits keeps its `look` when another one may help.
fn answered(
  recorded: Option(String),
  look: Option(Int),
  next: fn(Option(Int), mcp_plans.Answer) -> Response,
) -> Response {
  let part = fn(text, name) {
    json.parse(text, decode.at([name], decode.string))
  }
  case recorded {
    None -> next(look, mcp_plans.NoAnswer("nobody knows whether it was made"))
    Some(text) ->
      case part(text, "answer"), part(text, "error") {
        Ok(answer), _ -> next(look, mcp_plans.Answered(answer))
        // The tool says no, and it will say so again.
        _, Ok(why) -> next(None, mcp_plans.NoAnswer(why))
        _, _ -> next(look, mcp_plans.NoAnswer(text))
      }
  }
}
