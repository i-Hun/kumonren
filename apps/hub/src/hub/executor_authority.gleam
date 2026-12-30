//// Trace current delegation authority using only reads in the transaction.

import api_keys
import audit
import autonomy_store
import delegation
import gleam/bool
import gleam/list
import gleam/option
import gleam/result
import hub/access
import hub/claimed_meter
import hub/context.{type Context, Context, Conversations}
import hub/executor_access.{type Failure, Denied, Refused, Unavailable}
import hub/paying_session
import hub/split_guard
import hub/split_rights
import people
import pog
import registry
import rights
import sessions
import skill_curator

pub fn may_resume(
  tx: pog.Connection,
  context: Context,
  group: delegation.Split,
  part: delegation.Part,
) -> Result(Nil, Failure) {
  let context = reading(tx, context)
  use payer <- result.try(
    paying_session.of(tx, group.lead_session_id)
    |> result.map_error(executor_access.failed),
  )
  use #(edges, _) <- result.try(
    split_guard.ancestry(context, group.lead_session_id, group.lead_turn_id)
    |> result.map_error(executor_access.failed),
  )
  use _ <- result.try(hold(tx, payer, [#(group, part)], [group, ..edges]))
  use authority <- result.try(
    split_rights.resume(context, group, part)
    |> result.map_error(fn(stop) {
      case stop {
        split_rights.Refused(_) -> Denied
        split_rights.Unknown -> Unavailable
      }
    }),
  )
  use limit <- result.try(
    autonomy_store.delegation_depth(tx, authority.right.person)
    |> result.map_error(executor_access.failed),
  )
  bool.guard(
    authority.depth >= limit,
    Error(Refused("the delegation depth limit changed")),
    fn() { Ok(Nil) },
  )
}

/// Role and publication writes take other locks in a different order. As
/// in consultation admission, refuse a contended hold instead of waiting.
pub fn hold(
  tx: pog.Connection,
  payer: String,
  targets: List(#(delegation.Split, delegation.Part)),
  edges: List(delegation.Split),
) -> Result(Nil, Failure) {
  use held <- result.try(
    rights.try_hold_roles(tx) |> result.map_error(executor_access.failed),
  )
  use <- bool.guard(!held, Error(Unavailable))
  use _ <- result.try(
    api_keys.try_hold_payer(tx, payer) |> result.replace_error(Unavailable),
  )
  let addresses =
    list.append(
      list.map(targets, fn(pair) {
        split_rights.address(pair.1.agent, pair.0.lead_agent)
      }),
      list.map(edges, fn(edge) {
        split_rights.address("", edge.lead_agent)
      }),
    )
    |> list.filter_map(option.to_result(_, Nil))
    |> list.unique
  use #(scope, name) <- list.try_each(addresses)
  let record = registry.Record(scope, registry.Skill, name)
  use <- bool.guard(
    registry.try_hold_record(tx, record) != Ok(True),
    Error(Unavailable),
  )
  skill_curator.try_hold_archive(tx, scope, name)
  |> result.replace_error(Unavailable)
  |> result.try(fn(held) {
    bool.guard(!held, Error(Unavailable), fn() { Ok(Nil) })
  })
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
    is_active: fn(person) {
      case access.is_local(person) {
        True -> Ok(True)
        False -> people.is_active(people.in_transaction(tx), person)
      }
    },
    record: audit.record_action(tx, _),
  )
}
