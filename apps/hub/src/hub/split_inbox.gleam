//// Executor observations use the same ordered inbox as corrections. They
//// do not tell the engine to skip outstanding calls of a model reply.

import delegation
import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import history
import hub/agent_chain
import hub/agent_powers
import hub/context.{type Context}
import hub/context_plan
import hub/reply
import hub/split_parts
import hub/turn_access
import identity
import pog
import sessions
import wisp.{type Response}

/// Recovery and the access check stay outside the transaction. Even if a
/// replacement engine lacks the tool, catch up when a result is owed.
pub fn refresh(
  context: Context,
  grant: identity.Grant,
  missed: Bool,
  next: fn() -> Response,
) -> Response {
  use <- bool.lazy_guard(
    !missed && !list.contains(grant.tools, agent_powers.split_task),
    next,
  )
  case split_parts.refresh(context, grant.turn_id) {
    Ok(Nil) -> next()
    Error(_) -> reply.problem("try_again", 503)
  }
}

const peer = "peer "

pub fn peer_text(handle: String, attempt: String, text: String) -> String {
  let plain = text |> string.replace("\r\n", "\n") |> string.replace("\r", "\n")
  history.executor_notice_opening
  <> peer
  <> handle
  <> " attempt "
  <> attempt
  <> ":\n> "
  <> string.replace(plain, "\n", "\n> ")
}

/// A completion may have been queued or even offered before the share was
/// withdrawn. Resolve the actual bound task, including a closed split. Never
/// alter the text of a correction: its acknowledgement must match exactly.
pub fn release(
  context: Context,
  grant: identity.Grant,
  messages: List(#(Int, String)),
  next: fn() -> Response,
) -> Response {
  let ids =
    list.filter_map(messages, fn(message) {
      use <- bool.guard(
        !string.starts_with(message.1, history.executor_notice_opening),
        Error(Nil),
      )
      let notice =
        string.drop_start(
          message.1,
          string.length(history.executor_notice_opening),
        )
      use <- bool.guard(string.starts_with(notice, peer), Error(Nil))
      use #(label, _) <- result.map(string.split_once(
        notice,
        " completion:\n> done\n",
      ))
      // A pre-attempt receipt names only the task.
      case string.split_once(label, " attempt ") {
        Ok(pair) -> pair
        Error(Nil) -> #(label, "")
      }
    })
  use <- bool.lazy_guard(ids == [], next)
  let checked = {
    use tasks <- result.try(
      delegation.parts_of(context.database, [grant.session_id])
      |> result.replace_error(agent_chain.Unknown),
    )
    use #(task, attempt) <- list.try_each(ids)
    use #(_, session) <- result.try(
      list.find(tasks, fn(entry) { entry.0 == task })
      |> result.replace_error(agent_chain.Denied),
    )
    use expected <- result.try(
      delegation.expected(context.database, session)
      |> result.replace_error(agent_chain.Unknown),
    )
    use <- bool.guard(attempt != expected, Error(agent_chain.Denied))
    use split <- result.try(
      delegation.of_part(context.database, session)
      |> result.replace_error(agent_chain.Unknown),
    )
    case split {
      Some(split) if split.lead_turn_id == grant.turn_id && split.background -> {
        use part <- result.try(
          list.find(split.parts, fn(part) { part.task_id == task })
          |> result.replace_error(agent_chain.Denied),
        )
        agent_chain.result_allowed(context, split, part)
      }
      Some(_) | None -> Error(agent_chain.Denied)
    }
  }
  case checked {
    Ok(Nil) -> next()
    Error(agent_chain.Denied) -> turn_access.stop(context, grant)
    Error(agent_chain.Unknown) -> reply.problem("try_again", 503)
  }
}

/// The claim and any open calls are locked until the offer commits.
pub fn offer(
  transaction: pog.Connection,
  inbox: sessions.Inbox,
  billed: String,
  turn_id: String,
) -> Result(List(#(Int, String)), history.Refusal) {
  use messages <- result.try(
    inbox.pending() |> result.map_error(context_plan.refusal),
  )
  use <- bool.guard(messages == [], Ok(messages))
  use pinned <- result.try(
    context_plan.pinned(transaction, billed, turn_id)
    |> result.map_error(context_plan.refusal),
  )
  use <- bool.guard(pinned, Ok([]))
  use defer <- result.try(defer(transaction, turn_id, messages))
  use <- bool.guard(defer, Ok([]))
  inbox.offer()
  |> result.map_error(context_plan.refusal)
  |> result.replace(messages)
}

/// A real correction still takes precedence, together with the whole prefix.
fn defer(
  transaction: pog.Connection,
  turn_id: String,
  messages: List(#(Int, String)),
) -> Result(Bool, history.Refusal) {
  let updates =
    list.all(messages, fn(message) {
      string.starts_with(message.1, history.executor_notice_opening)
    })
  use <- bool.guard(!updates, Ok(False))
  use pending <- result.map(history.open_tools(transaction, [turn_id]))
  dict.has_key(pending, turn_id)
}
