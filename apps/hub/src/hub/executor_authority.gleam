//// Trace current delegation authority using only reads in the transaction.

import agent_fence
import api_keys
import audit
import autonomy_store
import delegation
import gleam/bool
import gleam/list
import gleam/option.{type Option}
import gleam/result
import hub/access
import hub/agent_chain
import hub/claimed_meter
import hub/context.{type Context, Context, Conversations}
import hub/executor_access.{type Failure, Denied, Refused, Unavailable}
import hub/key_owner
import hub/split_guard
import hub/split_rights
import identity
import people
import pog
import registry
import rights
import sessions
import skill_curator

/// Call with the person's depth row held. Lock sessions from root to leaf,
/// then the split rows. Stop and completion acquire sessions before splits.
pub fn admit(
  tx: pog.Connection,
  context: Context,
  grant: identity.Grant,
  person: String,
  targets: List(Option(#(String, String))),
) -> Result(Context, Failure) {
  let context = reading(tx, context)
  use _ <- result.try(executor_access.lock_owner(tx, person))
  use #(edges, _) <- result.try(
    split_guard.ancestry(context, grant.session_id, grant.turn_id)
    |> result.map_error(executor_access.failed),
  )
  use _ <- result.try(
    edges
    |> list.reverse
    |> list.try_each(fn(edge) {
      executor_access.lock_session(tx, edge.lead_session_id)
    }),
  )
  use _ <- result.try(executor_access.claim(tx, grant))
  use _ <- result.try(lock_edges(tx, edges))
  let payer = root_session(edges, grant.session_id)
  let named = split_rights.address("", option.unwrap(grant.written_agent, ""))
  use _ <- result.try(hold(tx, payer, [named, ..targets], edges))
  Ok(context)
}

pub fn may_resume(
  tx: pog.Connection,
  context: Context,
  group: delegation.Split,
  part: delegation.Part,
  prior_agent: Option(String),
) -> Result(Nil, Failure) {
  let context = reading(tx, context)
  use #(edges, _) <- result.try(
    split_guard.ancestry(context, group.lead_session_id, group.lead_turn_id)
    |> result.map_error(executor_access.failed),
  )
  use _ <- result.try(lock_edges(tx, edges))
  let payer = root_session(edges, group.lead_session_id)
  use _ <- result.try(
    hold(tx, payer, [split_rights.address(part.agent, group.lead_agent)], [
      group,
      ..edges
    ]),
  )
  use retired <- result.try(
    split_rights.retired(tx, part.agent, group.lead_agent)
    |> result.map_error(executor_access.failed),
  )
  use <- bool.guard(retired, Error(Refused("that agent is retired")))
  use depth <- result.try(
    agent_chain.completed(context, group, part, prior_agent)
    |> result.map_error(chain_error),
  )
  // The controller took the depth lock before locking any session.
  use limit <- result.try(
    autonomy_store.delegation_depth(tx, group.person)
    |> result.map_error(executor_access.failed),
  )
  bool.guard(
    depth > limit,
    Error(Refused("the delegation depth limit changed")),
    fn() { Ok(Nil) },
  )
}

pub fn chain_error(reason: agent_chain.Refusal) -> Failure {
  case reason {
    agent_chain.Denied -> Denied
    agent_chain.Unknown -> Unavailable
  }
}

fn root_session(edges: List(delegation.Split), direct: String) -> String {
  list.fold(edges, direct, fn(_, edge) { edge.lead_session_id })
}

pub fn lock_edges(
  tx: pog.Connection,
  edges: List(delegation.Split),
) -> Result(Nil, Failure) {
  edges
  |> list.reverse
  |> list.try_each(fn(edge) {
    delegation.lock_group(tx, edge.lead_turn_id, edge.call_id)
    |> result.replace(Nil)
    |> result.map_error(executor_access.failed)
  })
}

/// Role and publication writes take other locks in a different order. As
/// in consultation admission, refuse a contended hold instead of waiting.
pub fn hold(
  tx: pog.Connection,
  payer: String,
  targets: List(Option(#(String, String))),
  edges: List(delegation.Split),
) -> Result(Nil, Failure) {
  use _ <- result.try(held(rights.try_hold_roles(tx)))
  use _ <- result.try(
    api_keys.try_hold_payer(tx, payer) |> result.replace_error(Unavailable),
  )
  let addresses =
    list.append(
      targets,
      list.map(edges, fn(edge) { split_rights.address("", edge.lead_agent) }),
    )
    |> option.values
    |> list.unique
  use #(scope, name) <- list.try_each(addresses)
  let record = registry.Record(scope, registry.Skill, name)
  use _ <- result.try(held(agent_fence.try_hold(tx, scope, name)))
  use _ <- result.try(held(registry.try_hold_record(tx, record)))
  held(skill_curator.try_hold_archive(tx, scope, name))
}

fn held(lock: Result(Bool, error)) -> Result(Nil, Failure) {
  case lock {
    Ok(True) -> Ok(Nil)
    Ok(False) | Error(_) -> Error(Unavailable)
  }
}

pub fn reading(tx: pog.Connection, context: Context) -> Context {
  let store = rights.in_transaction(tx)
  let #(_, turns) = sessions.in_transaction(tx, True)
  Context(
    ..context,
    database: tx,
    turns:,
    conversations: Conversations(
      ..context.conversations,
      right: claimed_meter.session_right(store, _),
    ),
    is_active: key_owner.or_service(
      fn(person) {
        case access.is_local(person) {
          True -> Ok(True)
          False -> people.is_active(people.in_transaction(tx), person)
        }
      },
      True,
    ),
    record: audit.record_action(tx, _),
  )
}
