//// Send untrusted text to a live helper without scheduling work.

import autonomy_store
import delegation.{type Part, type Split}
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/agent_chain
import hub/context.{type Context}
import hub/executor_access.{type Failure, Claim, Denied, Refused, Unavailable}
import hub/executor_authority
import hub/held_call.{type Call}
import hub/message_intake
import hub/reply
import hub/send_reply
import hub/split_guard
import hub/split_inbox
import hub/split_rights
import hub/team_board/shared
import hub/turn_access
import hub/written_agent
import session_task
import sessions
import storage
import wisp.{type Response}

const sent = "sent"

const no_peer = "not sent: no live helper at that address"

const reused = "not sent: command already used with different arguments"

type Message {
  Message(handle: String, attempt: String, text: String)
}

type Endpoint {
  Endpoint(part: Part, edges: List(Split), root: Split, attempt: String)
}

fn arguments() -> decode.Decoder(Message) {
  use handle <- decode.field("handle", decode.string)
  use attempt <- decode.field("attempt", decode.string)
  use text <- decode.field("text", decode.string)
  use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
  let message = Message(handle, attempt, text)
  case
    dict.size(fields) == 3
    && turn_access.is_key(attempt)
    && handle != ""
    && !string.contains(handle <> text, "\u{0000}")
    && string.trim(text) != ""
    && list.length(string.to_utf_codepoints(text)) <= 3000
  {
    True -> decode.success(message)
    False -> decode.failure(message, "helper message")
  }
}

pub fn run(context: Context, call: Call) -> Response {
  case json.parse(call.arguments, arguments()) {
    Error(_) ->
      send_reply.done(
        "not sent: provide handle, attempt and nonempty text of at most 3000 characters",
      )
    Ok(message) ->
      case exchange(context, call, message) {
        Ok(receipt) -> send_reply.done(receipt)
        Error(Denied) -> send_reply.done(no_peer)
        Error(Refused(reason)) -> send_reply.done(reason)
        Error(Claim(reason)) -> reply.refuse(reason)
        Error(Unavailable) -> reply.problem("try_again", 503)
      }
  }
}

fn exchange(
  context: Context,
  call: Call,
  message: Message,
) -> Result(String, Failure) {
  use tx <- storage.transaction(context.database, executor_access.failed)
  let context = executor_authority.reading(tx, context)
  let grant = call.grant
  use from <- result.try(endpoint(context, grant.session_id, grant.turn_id))
  use peer <- result.try(
    delegation.part_session(tx, message.handle)
    |> result.map_error(executor_access.failed),
  )
  use session <- result.try(option.to_result(peer, Denied))
  use to <- result.try(endpoint(context, session, message.attempt))
  let person = from.root.person
  use <- bool.guard(
    from.root.lead_turn_id != to.root.lead_turn_id
      || from.root.lead_session_id != to.root.lead_session_id
      || person != to.root.person
      || from.part.session_id == to.part.session_id,
    Error(Denied),
  )
  use limit <- result.try(
    autonomy_store.lock_delegation_depth(tx, person)
    |> result.map_error(executor_access.failed),
  )
  use _ <- result.try(executor_access.lock_owner(tx, person))
  // As in split and claim, fence the depth and owner before either path.
  // A common root orders the two branches even for opposite-direction sends.
  let path = list.append(path(from), path(to)) |> list.unique
  use _ <- result.try(list.try_each(path, executor_access.lock_session(tx, _)))
  use _ <- result.try(executor_access.claim(tx, grant))
  use live <- result.try(
    session_task.lock_live_claim(tx, session, message.attempt)
    |> result.map_error(executor_access.failed),
  )
  use <- bool.guard(!live, Error(Denied))
  let edges = list.append(from.edges, to.edges)
  use _ <- result.try(executor_authority.lock_edges(tx, edges))
  let names = [
    split_rights.address("", option.unwrap(grant.written_agent, "")),
    split_rights.address(to.part.agent, direct_agent(to.edges)),
  ]
  use _ <- result.try(executor_authority.hold(
    tx,
    from.root.lead_session_id,
    names,
    edges,
  ))
  use retained <- result.try(
    written_agent.retained(tx, to.attempt)
    |> result.map_error(fn(reason) {
      case reason {
        written_agent.NotThere -> Denied
        written_agent.Unknown -> Unavailable
      }
    }),
  )
  use _ <- result.try(eligible(context, from, grant.written_agent, limit))
  use _ <- result.try(eligible(
    context,
    to,
    option.map(retained, fn(pin) { pin.0 }),
    limit,
  ))
  use _ <- result.try(
    list.try_each(path, fn(session) {
      message_intake.admit(tx, session) |> result.map_error(admission_error)
    }),
  )
  store(context, call, from, to, message)
}

fn direct_agent(edges: List(Split)) -> String {
  case edges {
    [edge, ..] -> edge.lead_agent
    [] -> ""
  }
}

fn admission_error(reason: sessions.Refusal) -> Failure {
  case
    reason == sessions.AgentQuarantined
    || reason == sessions.UnknownSession
    || reason == sessions.TurnFinished
    || reason == sessions.TurnStopped
  {
    True -> Denied
    False -> Claim(reason)
  }
}

fn endpoint(
  context: Context,
  session: String,
  attempt: String,
) -> Result(Endpoint, Failure) {
  use #(edges, _) <- result.try(
    split_guard.ancestry(context, session, attempt)
    |> result.map_error(executor_access.failed),
  )
  case edges {
    [] -> Error(Denied)
    [direct, ..] -> {
      use part <- result.try(
        list.find(direct.parts, fn(part) { part.session_id == session })
        |> result.replace_error(Denied),
      )
      use root <- result.map(list.last(edges) |> result.replace_error(Denied))
      Endpoint(part, edges, root, attempt)
    }
  }
}

fn path(end: Endpoint) -> List(String) {
  [
    end.part.session_id,
    ..list.map(end.edges, fn(edge) { edge.lead_session_id })
  ]
  |> list.reverse
}

fn eligible(
  context: Context,
  end: Endpoint,
  written: Option(String),
  limit: Int,
) -> Result(Nil, Failure) {
  use standing <- result.try(
    agent_chain.owner(context, end.part.session_id)
    |> result.map_error(executor_authority.chain_error),
  )
  use allowed <- result.try(
    agent_chain.check_standing(context, standing, end.attempt, written)
    |> result.map_error(executor_authority.chain_error),
  )
  bool.guard(
    allowed.depth == 0
      || allowed.depth > limit
      || allowed.root != end.root.lead_turn_id
      || allowed.right.person != end.root.person,
    Error(Denied),
    fn() { Ok(Nil) },
  )
}

fn store(
  context: Context,
  call: Call,
  from: Endpoint,
  to: Endpoint,
  message: Message,
) -> Result(String, Failure) {
  let tx = context.database
  let turn = call.grant.turn_id
  let digest = shared.digest([call.tool, call.arguments])
  use saved <- result.try(
    delegation.command(tx, turn, call.id)
    |> result.map_error(executor_access.failed),
  )
  case saved {
    Some(#(seen, _)) if seen != digest -> Ok(reused)
    Some(#(_, receipt)) -> Ok(receipt)
    None -> {
      let key = shared.digest(["peer", turn, call.id])
      let body = split_inbox.peer_text(from.part.task_id, turn, message.text)
      use delivered <- result.try(
        session_task.notify_peer(
          tx,
          to.part.session_id,
          to.attempt,
          key,
          body,
          #(turn, call.grant.claim_number),
        )
        |> result.map_error(executor_access.failed),
      )
      use <- bool.guard(!delivered, Error(Denied))
      use _ <- result.map(
        delegation.save_command(
          tx,
          turn,
          call.id,
          message.handle,
          to.attempt,
          "message",
          digest,
          sent,
        )
        |> result.map_error(executor_access.failed),
      )
      sent
    }
  }
}
