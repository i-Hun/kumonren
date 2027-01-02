//// The engine routes of the tools that reach the outside: a call that
//// a person may have to allow first, and a turn that waits for them.

import approvals
import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/agent_powers
import hub/answer
import hub/approval_target as target
import hub/ask_agent
import hub/autonomy
import hub/browser_tool
import hub/card_blocked
import hub/ceiling
import hub/chat_message_tool
import hub/context.{type Context}
import hub/control_executor
import hub/conversation_mode_tool
import hub/gateway.{type Gateway}
import hub/held_call.{type Call, Call}
import hub/helper_message

import hub/machine_tool
import hub/mcp/free_call
import hub/mcp/tools_api
import hub/media_tools
import hub/memory_tools
import hub/model_choice
import hub/named_approvers
import hub/person_calls
import hub/personal_tools
import hub/prerequisite_read
import hub/question_api
import hub/reply
import hub/schedule_tool
import hub/send_record
import hub/send_reply
import hub/send_text
import hub/session_search_tool
import hub/shared_grant
import hub/shared_thread
import hub/split_task
import hub/task_reply
import hub/tool_call_id
import hub/turn_access
import hub/turn_wait
import hub/wake_tool
import hub/webhook/report
import hub/wiki_tools
import identity
import mcp_calls
import questions
import sessions
import storage
import wisp.{type Request, type Response}

/// The model calls the tool by this name.
pub const tool = "send"

const arguments_text =
  "not sent: the arguments must be an object with the string \"text\" alone"

/// The tools of a grant: `send` only when there is a receiver.
pub fn granted(context: Context, tools: List(String)) -> List(String) {
  let tools =
    tools_api.granted(context, list.append(tools, [question_api.tool]))
  let tools = list.append(tools, media_tools.offered(context.media))
  case context.send {
    Some(_) -> list.append(tools, [tool])
    None -> tools
  }
}

/// The answer is what the model reads, whether the call was sent, waits or was
/// refused.
pub fn handle(request: Request, context: Context, turn_id: String) -> Response {
  use _ <- turn_access.require_turn_or_shared(request, context, turn_id)
  use _ <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_turn_or_shared(request, context, turn_id)
  let decoder = {
    use call_id <- decode.field("call_id", decode.string)
    use name <- decode.field("tool", decode.string)
    use arguments <- decode.field("arguments", decode.string)
    // An engine from before lists of calls does not say.
    use whole <- decode.optional_field("whole", False, decode.bool)
    decode.success(#(call_id, name, arguments, whole))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(call_id, name, arguments, whole)) -> {
      use <- bool.guard(
        !tool_call_id.valid(call_id),
        reply.problem("invalid_body", 422),
      )
      let granted = list.contains(grant.tools, name)
      // The one tool of a shared thread; nothing else of it goes further.
      use <- bool.lazy_guard(grant.agent == shared_grant.agent, fn() {
        case granted && name == shared_grant.create_card {
          True -> {
            use <- holding(context, grant)
            shared_thread.run_card(context, grant, arguments)
          }
          False -> denied(context, grant)
        }
      })
      let call = Call(grant:, id: call_id, tool: name, arguments:)
      use context <- ceiling.within(context, grant.session_id)
      let browses = !whole && browser_tool.serves(name)
      use <- check_caller(context, call)
      use <- turn_access.require_open_split(context, grant)
      use <- media_tools.run_or(context, call, holding(context, grant, _))
      case context.send, context.mcp, memory_tools.is_ours(name) {
        Some(gateway), _, _ if granted && name == tool -> {
          use <- holding(context, grant)
          run(context, gateway, call)
        }
        _, _, True if granted -> memory_tools.run(context, call)
        _, _, _ if granted && browses -> {
          use <- holding(context, grant)
          browser_tool.run(context, call, fn() { denied(context, grant) })
        }
        _, _, _ if granted && name == personal_tools.search ->
          session_search_tool.run(context, call, fn() { denied(context, grant) })
        _, _, _ if granted && !whole && name == personal_tools.machine ->
          machine_tool.run(context, call, fn() { denied(context, grant) })
        _, _, _
          if granted
          && { name == wiki_tools.search_tool || name == wiki_tools.read_tool }
        -> wiki_tools.run(context, call)
        _, _, _ if granted && name == task_reply.tool -> {
          use person <- held_call.may_work(context, grant)
          task_reply.run(context, call, person)
        }
        _, _, _ if granted && name == card_blocked.tool -> {
          use person <- held_call.may_work(context, grant)
          card_blocked.run(context, call, person)
        }
        _, _, _ if granted && name == prerequisite_read.tool -> {
          use person <- held_call.may_work(context, grant)
          prerequisite_read.run(context, call, person)
        }
        _, _, _ if granted && name == question_api.tool -> {
          use <- holding(context, grant)
          question_api.ask(context, call)
        }
        _, _, _ if granted && name == schedule_tool.tool -> {
          use <- holding(context, grant)
          schedule_tool.run(context, call)
        }
        _, _, _ if granted && name == conversation_mode_tool.tool -> {
          use <- holding(context, grant)
          conversation_mode_tool.run(context, call)
        }
        _, _, _ if granted && name == wake_tool.tool -> {
          use <- holding(context, grant)
          wake_tool.run(context, call)
        }
        _, _, _ if granted && name == chat_message_tool.tool -> {
          use <- holding(context, grant)
          chat_message_tool.run(context, call)
        }
        _, _, _ if granted && name == agent_powers.ask_agent -> {
          use right <- turn_access.require_claim(context, grant)
          let token = reply.bearer(request) |> option.unwrap("")
          ask_agent.run(context, call, token, right)
        }
        _, _, _ if granted && name == agent_powers.split_task -> {
          use <- holding(context, grant)
          split_task.run(context, call, fn() { denied(context, grant) })
        }

        _, _, _ if granted && name == agent_powers.message_helper -> {
          use <- holding(context, grant)
          helper_message.run(context, call)
        }
        _, _, _ if granted && name == agent_powers.control_executor -> {
          use <- holding(context, grant)
          // Authenticate the lead's route; a continuation needs the catalogue
          // to resolve the saved route of a different conversation.
          use _ <- model_choice.require(context, grant)
          control_executor.run(context, call, fn() { denied(context, grant) })
        }
        _, Some(mcp), _ if granted -> {
          use <- bool.lazy_guard(!tools_api.is_ours(name), fn() {
            denied(context, grant)
          })
          use <- holding(context, grant)
          let token = reply.bearer(request) |> option.unwrap("")
          let reader = case whole {
            True -> mcp_calls.for_program
            False -> mcp_calls.for_model
          }
          tools_api.run(context, mcp, token, call, reader:)
        }
        _, _, _ -> denied(context, grant)
      }
    }
  }
}

fn denied(context: Context, grant: identity.Grant) -> Response {
  turn_access.tool_refused(context, grant)
  reply.problem("tool_denied", 403)
}

/// Stores the deadline of the open question, or the next look of a plan,
/// if there still is one, and ends the claim.
pub fn wait(request: Request, context: Context, turn_id: String) -> Response {
  use grant <- turn_access.require_turn(request, context, turn_id)
  use _ <- turn_access.require_key(request)
  let done = {
    use transaction <- storage.transaction(context.database, fn(failure) {
      held_call.Stored(send_record.unavailable(failure))
    })
    // The session and the turn are locked before the question is read.
    use _ <- result.try(
      sessions.lock_claim(
        transaction,
        grant.session_id,
        turn_id,
        grant.claim_number,
      )
      |> result.map_error(held_call.Claim),
    )
    use asks <- result.try(
      approvals.open_question(transaction, turn_id)
      |> result.map_error(held_call.Stored),
    )
    use question <- result.try(
      questions.open(transaction, turn_id)
      |> result.map_error(fn(failure) {
        held_call.Stored(send_record.unavailable(failure))
      }),
    )
    use unattended <- result.try(turn_wait.unattended(transaction, turn_id))
    // A question to a person comes first, then the next look at slow work; the
    // parts of a split wait behind both.
    let answer_until =
      option.map(asks, fn(asks) { asks.expires_at })
      |> option.or(option.map(question, fn(question) { question.expires_at }))
    let until = answer_until |> option.or(unattended)
    use Nil <- result.try(
      sessions.wait_claim(transaction, turn_id, grant.claim_number, until)
      |> result.map_error(held_call.Claim),
    )
    // A plan that looks again and the parts of a split wait for no person.
    case answer_until, context.webhooks {
      Some(_), Some(_) ->
        report.waits(transaction, grant.session_id, turn_id)
        |> result.map_error(fn(failure) {
          held_call.Stored(send_record.unavailable(failure))
        })
      Some(_), None | None, _ -> Ok(Nil)
    }
  }
  case done {
    Ok(Nil) -> reply.ok([#("state", json.string("released"))], 200)
    Error(failure) -> held_call.failed(failure)
  }
}

/// Keeps the turn with its engine; the right to act is asked where it matters.
fn holding(
  context: Context,
  grant: identity.Grant,
  next: fn() -> Response,
) -> Response {
  case
    sessions.renew_claim(
      context.turns,
      turn_id: grant.turn_id,
      claim_number: grant.claim_number,
      lease_seconds: context.claim_seconds,
    )
  {
    Ok(Nil) -> next()
    Error(refusal) -> reply.refuse(refusal)
  }
}

// Reads of memory and past conversations stop a revoked turn. Outbound calls
// report non-dispatch.
fn check_caller(
  context: Context,
  call: Call,
  next: fn() -> Response,
) -> Response {
  let reads =
    memory_tools.is_ours(call.tool) || call.tool == personal_tools.search
  use <- bool.lazy_guard(reads, next)
  use _ <- held_call.may_work(context, call.grant)
  next()
}

fn run(context: Context, gateway: Gateway, call: Call) -> Response {
  case answer.personal(call.arguments) {
    Error(_) -> send_reply.done(arguments_text)
    Ok(text) -> {
      // What became of the call counts also when the level has changed since, and a
      // person who was asked decides also when nobody would be asked now.
      use question <- held_call.asked(context, call)
      let route = target.fingerprint(gateway.url)
      let action = Call(..call, arguments: target.bind(call.arguments, route))
      use <- held_call.recorded(context, action)
      use <- free_call.recorded(context, call, route)
      use ruled <- ruled(context, call.tool)
      use governed <- governed(context, call)
      let asks =
        question != None
        || autonomy.asks_send(context.autonomy, ruled:)
        || person_calls.asks_send(governed)
      use <- bool.lazy_guard(!asks, fn() {
        send_text.freely(context, gateway, call, text, governed)
      })
      use allowed <- held_call.run(context, action, view: held_call.view(text))
      send_text.once(context, gateway, action, text, allowed)
    }
  }
}

/// Whether a rule names who allows this tool.
fn ruled(
  context: Context,
  tool: String,
  next: fn(Bool) -> Response,
) -> Response {
  case named_approvers.ruled(context, tool) {
    Ok(ruled) -> next(ruled)
    Error(refusal) -> held_call.failed(held_call.Stored(refusal))
  }
}

fn governed(
  context: Context,
  call: Call,
  next: fn(person_calls.Governed) -> Response,
) -> Response {
  case person_calls.of(context, call.grant.session_id) {
    Ok(governed) -> next(governed)
    Error(person_calls.Unread) -> reply.problem("try_again", 503)
  }
}
