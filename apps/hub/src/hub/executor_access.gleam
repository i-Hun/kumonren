//// Authorize the calling lead and the named assignment before revealing any
//// state, including on a replay. Confirm the database fences under lock.

import api_keys
import delegation.{type Part, type Split}
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/claimed_meter
import hub/context.{type Context, Context}
import hub/key_session
import hub/message_intake
import hub/model_choice
import hub/person_answers
import hub/split_guard
import hub/split_rights
import hub/split_scope
import hub/written_agent
import identity
import models
import people
import pog
import rights
import session_task
import sessions
import storage
import usage

pub type Failure {
  Denied
  Refused(String)
  Claim(sessions.Refusal)
  Unavailable
}

pub fn failed(error: storage.Failure) -> Failure {
  split_guard.log(error)
  Unavailable
}

fn refused(stop: split_rights.Stop) -> Failure {
  case stop {
    split_rights.Refused(_) -> Denied
    split_rights.Unknown -> Unavailable
  }
}

pub fn target(
  context: Context,
  grant: identity.Grant,
  handle: String,
  resume: Bool,
) -> Result(#(Split, Part), Failure) {
  use lead <- result.try(
    split_rights.lead(context, grant) |> result.map_error(refused),
  )
  use session <- result.try(
    delegation.executor(context.database, handle, grant.turn_id)
    |> result.map_error(failed),
  )
  use session <- result.try(option.to_result(session, Denied))
  use group <- result.try(
    delegation.of_part(context.database, session) |> result.map_error(failed),
  )
  use group <- result.try(option.to_result(group, Denied))
  use pinned <- result.try(case group.lead_agent {
    "" -> Ok(None)
    version ->
      written_agent.pinned(version)
      |> option.to_result(Denied)
      |> result.map(Some)
  })
  use <- bool.guard(
    !group.background
      || group.lead_session_id != grant.session_id
      || group.lead_turn_id != grant.turn_id
      || group.person != lead.right.person
      || group.team != lead.team
      || pinned != option.then(grant.written_agent, written_agent.pinned),
    Error(Denied),
  )
  use part <- result.try(
    list.find(group.parts, fn(p) { p.task_id == handle })
    |> result.replace_error(Denied),
  )
  use right <- result.try(
    access.may_work(context, session)
    |> result.map_error(fn(problem) {
      case problem {
        access.Unknown -> Unavailable
        access.NotActive | access.KeyEnded -> Denied
      }
    }),
  )
  use <- bool.guard(!same(right, group), Error(Denied))
  let address = split_rights.address(part.agent, group.lead_agent)
  use _ <- result.try(case address {
    None -> Ok(Nil)
    Some(#(scope, name)) if resume ->
      written_agent.may_use(
        context,
        right.person,
        right.team,
        scope <> "/" <> name,
      )
      |> result.replace(Nil)
      |> result.map_error(fn(reason) {
        case reason {
          written_agent.NotThere -> Denied
          written_agent.Unknown -> Unavailable
        }
      })
    Some(#(scope, name)) ->
      split_rights.check(
        context,
        right,
        lead.agent,
        lead.address,
        scope <> "/" <> name,
      )
      |> result.map_error(refused)
      |> result.replace(Nil)
  })
  Ok(#(group, part))
}

/// A team split also needs the person to be in the team still.
fn same(right: rights.SessionRight, split: Split) -> Bool {
  split_scope.matches(split, right)
  && case split_scope.team_scope(split.team) {
    Some(team) -> list.contains(right.scopes, team)
    None -> True
  }
}

pub fn lock(
  tx: pog.Connection,
  context: Context,
  grant: identity.Grant,
  group: Split,
  part: Part,
  lock_leads: Bool,
) -> Result(Nil, Failure) {
  use _ <- result.try(lock_owner(tx, group.person))
  use _ <- result.try(case lock_leads {
    True -> lock_ancestors(tx, context, grant)
    False -> Ok(Nil)
  })
  use _ <- result.try(claim(tx, grant))
  use _ <- result.try(lock_session(tx, part.session_id))
  use _ <- result.try(
    delegation.lock_group(tx, group.lead_turn_id, group.call_id)
    |> result.map_error(failed),
  )
  use _ <- result.try(
    list.try_each([group.lead_session_id, part.session_id], fn(session) {
      use right <- result.try(
        claimed_meter.session_right(rights.in_transaction(tx), session)
        |> result.replace_error(Unavailable),
      )
      use <- bool.guard(!same(right, group), Error(Denied))
      message_intake.admit(tx, session) |> result.map_error(Claim)
    }),
  )
  let scoped = Context(..context, database: tx)
  use _ <- result.try(key_session.works(
    scoped,
    grant.session_id,
    Denied,
    Unavailable,
  ))
  use chosen <- result.try(
    written_agent.chosen(scoped, part.session_id)
    |> result.replace_error(Unavailable),
  )
  let expected = written_agent.executor_address(part.agent, group.lead_agent)
  use <- bool.guard(
    option.map(chosen, fn(pair) { pair.0 }) != expected,
    Error(Denied),
  )
  // An authorized lead can recover an existing receipt after the deadline.
  // Recheck its lease after waiting for all the locks.
  claim(tx, grant)
}

pub fn lock_owner(tx: pog.Connection, person: String) -> Result(Nil, Failure) {
  // Team keys act through a service principal without a People row. The
  // delegation authority check locks and validates the actual root payer.
  use active <- result.try(
    case
      access.is_local(person) || result.is_ok(api_keys.key_of_principal(person))
    {
      True -> Ok(True)
      False ->
        people.lock_active(tx, person)
        |> person_answers.logged_people
        |> result.replace_error(Unavailable)
    },
  )
  bool.guard(!active, Error(Denied), fn() { Ok(Nil) })
}

/// Ancestors can stop while a direct parent still has its claim.
fn lock_ancestors(
  tx: pog.Connection,
  context: Context,
  grant: identity.Grant,
) -> Result(Nil, Failure) {
  let context = Context(..context, database: tx)
  use #(edges, _) <- result.try(
    split_guard.ancestry(context, grant.session_id, grant.turn_id)
    |> result.map_error(failed),
  )
  // Follow the same lock order as a lead controlling its own helper.
  edges
  |> list.reverse
  |> list.try_each(fn(edge) {
    use _ <- result.try(lock_session(tx, edge.lead_session_id))
    message_intake.admit(tx, edge.lead_session_id) |> result.map_error(Claim)
  })
}

pub fn lock_session(
  tx: pog.Connection,
  session: String,
) -> Result(Nil, Failure) {
  session_task.lock(tx, session) |> result.map_error(failed)
}

pub fn claim(
  tx: pog.Connection,
  grant: identity.Grant,
) -> Result(Nil, Failure) {
  sessions.lock_claim(tx, grant.session_id, grant.turn_id, grant.claim_number)
  |> result.replace(Nil)
  |> result.map_error(Claim)
}

pub fn live(
  tx: pog.Connection,
  grant: identity.Grant,
  group: Split,
) -> Result(Nil, Failure) {
  use _ <- result.try(claim(tx, grant))
  use #(_, live) <- result.try(
    delegation.lock_group(tx, group.lead_turn_id, group.call_id)
    |> result.map_error(failed),
  )
  use <- bool.guard(!live, Error(Refused("deadline passed")))
  Ok(Nil)
}

/// Use the lead's ledger, including held reservations from earlier attempts.
/// On continuation this runs after reopening, so headroom includes this group.
pub fn budget(
  tx: pog.Connection,
  context: Context,
  group: Split,
  part: Part,
  turn: String,
  saved: Option(String),
) -> Result(Nil, Failure) {
  let context = Context(..context, database: tx)
  use lead <- result.try(
    split_guard.billed(context, group.lead_session_id, group.lead_turn_id)
    |> result.replace_error(Unavailable),
  )
  use route <- result.try(
    case saved {
      Some(_) -> model_choice.for_budget(context, part.session_id, turn, saved)
      None -> {
        use name <- result.try(split_guard.lead_model(context, group))
        model_choice.for_budget(
          context,
          group.lead_session_id,
          group.lead_turn_id,
          name,
        )
      }
    }
    |> result.map_error(Claim),
  )
  use context <- result.try(option.to_result(
    route,
    Refused("the model is no longer available"),
  ))
  use _ <- result.try(usage.lock_turn(tx, lead) |> result.map_error(failed))
  use #(used, count) <- result.try(
    usage.turn_used(tx, lead, "") |> result.map_error(failed),
  )
  use #(room, requests) <- result.try(
    claimed_meter.leave(tx, turn, lead, context.answer_route)
    |> result.map_error(failed),
  )
  let exhausted = Error(Refused("shared budget exhausted"))
  use <- bool.guard(
    count + requests >= context.turn_request_limit
      || used + room + models.smallest_request_micro(context.route)
      > context.turn_limit_micro,
    exhausted,
  )
  use payers <- result.try(
    claimed_meter.payers(tx, group.lead_session_id)
    |> result.replace_error(Unavailable),
  )
  use spent <- result.try(
    usage.exhausted(tx, context.account, context.period, payers)
    |> result.map_error(failed),
  )
  use <- bool.guard(spent, exhausted)
  Ok(Nil)
}
