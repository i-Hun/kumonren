//// One call of a plan (ADR-0070): it goes when the records of the hub say that
//// the one before it succeeded, with the values of earlier answers in its
//// arguments, and it succeeds when its answer is what the plan expects.

import approvals
import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/context.{type Context}
import hub/held_call.{type Call, Call}
import hub/mcp/free_call
import hub/reply
import hub/send_record
import hub/send_reply
import mcp_calls
import mcp_hub
import mcp_plans
import wisp.{type Response}

/// The yes is too old, or it was a no.
const no_yes_text =
  "not sent: this plan has no yes that still counts. Make a new plan of what is left"

/// Finds a tool, or answers without `next`.
pub type Known =
  fn(String, fn(mcp_hub.Tool) -> Response) -> Response

/// Runs a call that belongs to a plan. Its arguments are the line of the file.
pub fn run(
  context: Context,
  call: Call,
  known: Known,
  call_once: fn(Call) -> Response,
  otherwise: fn() -> Response,
) -> Response {
  case place(call.id) {
    None -> otherwise()
    Some(#(list_id, number)) -> {
      let turn_id = call.grant.turn_id
      let text = call.arguments
      let next =
        mcp_plans.next_line(context.db, turn_id:, list_id:, number:, text:)
      case next, mcp_calls.read_call(text) {
        Error(refusal), _ -> free_call.refused(refusal)
        Ok(mcp_plans.Free), _ -> otherwise()
        Ok(mcp_plans.Stopped(why:)), _ -> send_reply.done("not made: " <> why)
        Ok(mcp_plans.Go(_)), Error(_) -> reply.defect("a line without a call")
        Ok(mcp_plans.Go(arguments:)), Ok(#(tool, _)) -> {
          let made = Call(..call, tool:, arguments:)
          use <- allowed(context, made, list_id, known)
          let response = call_once(made)
          use answer <- answered(context, made, response)
          let finished =
            mcp_plans.finish_line(
              context.db,
              turn_id:,
              list_id:,
              number:,
              text:,
              answer:,
            )
          case finished {
            Ok(Ok(Nil)) -> response
            Ok(Error(why)) ->
              json.object([
                #(
                  "error",
                  json.string(
                    "the check of the plan failed: "
                    <> mcp_plans.unmet_to_string(why),
                  ),
                ),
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

/// The list and the number in the id of a call, as the engine makes it.
fn place(id: String) -> Option(#(String, Int)) {
  case string.split(id, "/") |> list.reverse {
    [number, first, ..rest] -> {
      use number <- option.map(int.parse(number) |> option.from_result)
      #(list.reverse([first, ..rest]) |> string.join("/"), number)
    }
    _ -> None
  }
}

/// Gives the call its yes when its tool asks and the person allowed the plan. When
/// nobody was asked about the plan, because no tool asked then, the call asks.
fn allowed(
  context: Context,
  call: Call,
  list_id: String,
  known: Known,
  next: fn() -> Response,
) -> Response {
  let turn_id = call.grant.turn_id
  let id = send_record.request_id(turn_id, call.id)
  use before <- question(context, id)
  // What became of a call counts also when its tool is gone.
  use <- bool.lazy_guard(before, next)
  use <- bool.lazy_guard(result_of(context, call) != Ok(None), next)
  use tool <- known(call.tool)
  use <- bool.lazy_guard(tool.mode != mcp_hub.ask, next)
  let plan_id = send_record.request_id(turn_id, list_id)
  // Stop may pass here: the send locks the claim before it uses the yes.
  let step = #(id, call.tool, call.arguments)
  case approvals.allow_step(context.db, plan_id, turn_id, step) {
    Error(refusal) -> held_call.failed(held_call.Stored(refusal))
    Ok(Nil) -> {
      use has_yes <- question(context, id)
      use <- bool.lazy_guard(has_yes, next)
      use was_asked <- question(context, plan_id)
      use <- bool.lazy_guard(!was_asked, next)
      send_reply.done(no_yes_text)
    }
  }
}

fn question(
  context: Context,
  id: String,
  next: fn(Bool) -> Response,
) -> Response {
  case approvals.find_question(context.db, id) {
    Ok(found) -> next(found != None)
    Error(refusal) -> held_call.failed(held_call.Stored(refusal))
  }
}

/// `next` gets what the tool answered. Anything else ends the plan with the
/// response that is there: an error, a refusal, an unknown outcome or a wait.
fn answered(
  context: Context,
  call: Call,
  response: Response,
  next: fn(String) -> Response,
) -> Response {
  case result_of(context, call) {
    Error(problem) -> problem
    Ok(None) -> response
    Ok(Some(text)) ->
      case json.parse(text, decode.at(["answer"], decode.string)) {
        Ok(answer) -> next(answer)
        Error(_) -> response
      }
  }
}

/// The record of the call, which the engine cannot change.
fn result_of(context: Context, call: Call) -> Result(Option(String), Response) {
  let turn_id = call.grant.turn_id
  case approvals.find_send(context.db, turn_id, call.id) {
    Error(refusal) -> Error(held_call.failed(held_call.Stored(refusal)))
    Ok(Some(approvals.Send(result:))) -> Ok(result)
    Ok(None) -> {
      let found =
        mcp_calls.find_call(
          context.db,
          turn_id:,
          call_id: call.id,
          tool: call.tool,
          arguments: call.arguments,
        )
      case found {
        Ok(mcp_calls.Finished(result:)) -> Ok(Some(result))
        Ok(mcp_calls.New)
        | Ok(mcp_calls.Unfinished)
        | Ok(mcp_calls.Reused)
        | Ok(mcp_calls.TooMany) -> Ok(None)
        Error(refusal) -> Error(free_call.refused(refusal))
      }
    }
  }
}
