//// Read current delegation authority before handing an executor to an engine.

import autonomy_store
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/agent_chain
import hub/context.{type Context}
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

/// Recheck the live chain, then admit an executor under the same lock taken
/// by a settings write. Ordinary turns do not depend on the ceiling.
pub fn deliver(
  context: Context,
  grant: identity.Grant,
  give_up: fn(String) -> Response,
  next: fn() -> Response,
) -> Response {
  case turn_access.authority(context, grant) {
    Error(agent_chain.Unknown) -> reply.problem("try_again", 503)
    Error(agent_chain.Denied) -> give_up("agent_not_available")
    Ok(authority) if authority.depth == 0 -> next()
    Ok(authority) -> {
      let within = {
        use tx <- storage.transaction(context.database, split_guard.unread)
        use limit <- result.map(
          autonomy_store.lock_delegation_depth(tx, authority.right.person)
          |> result.map_error(split_guard.unread),
        )
        authority.depth <= limit
      }
      case within {
        Ok(True) -> next()
        Ok(False) -> give_up("delegation_depth")
        Error(_) -> reply.problem("try_again", 503)
      }
    }
  }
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
