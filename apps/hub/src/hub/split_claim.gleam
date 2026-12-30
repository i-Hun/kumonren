//// Read current delegation authority before handing an executor to an engine.

import autonomy_store
import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/agent_chain
import hub/context.{type Context}
import hub/executor_access.{type Failure, Claim, Denied, Refused, Unavailable}
import hub/executor_authority
import hub/message_intake
import hub/reply
import hub/split_guard
import hub/split_parts
import hub/split_rights
import hub/turn_access
import hub/written_agent.{type Answering}
import identity
import rights.{type SessionRight}
import storage
import wisp.{type Response}

pub fn check(
  context: Context,
  session_id: String,
  right: SessionRight,
  turn_id: String,
  written: Option(Answering),
  give_up: fn(String) -> Response,
  next: fn(Bool) -> Response,
) -> Response {
  let again = fn() { reply.problem("try_again", 503) }
  case split_guard.split_of(context, session_id) {
    Error(split_guard.Unread) -> again()
    Ok(None) -> {
      use may <- split_rights.offered(context, right, session_id, again)
      case may {
        False -> next(False)
        True -> at_depth(context, right.person, 0, give_up, next)
      }
    }
    Ok(Some(split)) -> {
      let version = option.map(written, fn(answer) { answer.version })
      case agent_chain.check(context, right, session_id, turn_id, version) {
        Ok(authority) if authority.depth == 0 -> next(False)
        Ok(authority) ->
          at_depth(context, right.person, authority.depth, give_up, next)
        Error(agent_chain.Unknown) -> again()
        Error(agent_chain.Denied) ->
          case split_guard.may_work(context, split) {
            Error(split_guard.Unread) -> again()
            Ok(False) -> give_up(split_parts.over_code)
            Ok(True) -> give_up("agent_not_available")
          }
      }
    }
  }
}

/// Recheck the live chain only after acquiring the fences that protect it.
pub fn deliver(
  context: Context,
  grant: identity.Grant,
  give_up: fn(String) -> Response,
  next: fn() -> Response,
) -> Response {
  let admitted = case
    split_guard.part_of(context, grant.session_id, grant.turn_id)
  {
    Error(_) -> Error(Unavailable)
    Ok(None) -> ordinary(context, grant)
    Ok(Some(split)) -> admit(context, grant, split.person)
  }
  case admitted {
    Ok(Nil) -> next()
    Error(Claim(refusal)) -> reply.refuse(refusal)
    Error(Refused(code)) -> give_up(code)
    Error(Denied) -> give_up("agent_not_available")
    Error(Unavailable) -> reply.problem("try_again", 503)
  }
}

fn ordinary(context: Context, grant: identity.Grant) -> Result(Nil, Failure) {
  use _ <- result.try(case grant.written_agent {
    None -> Ok(Nil)
    Some(_) ->
      message_intake.admit_claim(context.database, grant)
      |> result.map_error(Claim)
  })
  turn_access.authority(context, grant)
  |> result.map_error(executor_authority.chain_error)
  |> result.try(fn(authority) {
    bool.guard(authority.depth != 0, Error(Unavailable), fn() { Ok(Nil) })
  })
}

fn admit(
  context: Context,
  grant: identity.Grant,
  person: String,
) -> Result(Nil, Failure) {
  use tx <- storage.transaction(context.database, executor_access.failed)
  use limit <- result.try(
    autonomy_store.lock_delegation_depth(tx, person)
    |> result.map_error(executor_access.failed),
  )
  use context <- result.try(
    executor_authority.admit(tx, context, grant, person, []),
  )
  use authority <- result.try(
    turn_access.authority(context, grant)
    |> result.map_error(executor_authority.chain_error),
  )
  use <- bool.guard(
    authority.depth == 0 || authority.right.person != person,
    Error(Denied),
  )
  use <- bool.guard(authority.depth > limit, Error(Refused("delegation_depth")))
  use _ <- result.try(case grant.written_agent {
    None -> Ok(Nil)
    Some(_) ->
      message_intake.admit(tx, grant.session_id) |> result.map_error(Claim)
  })
  executor_access.claim(tx, grant)
}

fn at_depth(
  context: Context,
  person: String,
  depth: Int,
  give_up: fn(String) -> Response,
  next: fn(Bool) -> Response,
) -> Response {
  case autonomy_store.delegation_depth(context.database, person) {
    Ok(limit) if depth > limit -> give_up("delegation_depth")
    Ok(limit) -> next(depth < limit)
    Error(failure) -> {
      split_guard.log(failure)
      reply.problem("try_again", 503)
    }
  }
}
