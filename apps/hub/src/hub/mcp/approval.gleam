//// Whether a person allowed the call that the gateway is about to send. The yes
//// is used up here and nowhere else.

import approvals
import gleam/bool
import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import gleam/string
import hub/approval_target as target
import hub/autonomy
import hub/call_review
import hub/ceiling
import hub/change_dispatch
import hub/context.{type Context}
import hub/held_call.{type Call, type Failure, Allowed, Call}
import hub/mcp/bindings
import hub/mcp/caller
import hub/mcp/own_held
import hub/person_calls
import hub/send_record
import identity
import mcp_calls
import mcp_hub.{type Approval, type CallerRefusal}
import pog
import sessions
import storage

/// The answers of `approvals` when there is no yes for this call.
const no_yes = [
  approvals.UnknownRequest,
  approvals.ApprovalStale,
  approvals.NotDecided,
  approvals.Denied,
  approvals.Cancelled,
  approvals.Expired,
  approvals.AlreadyUsed,
]

/// `approved` once for a call that a person allowed, with this tool and these
/// arguments, and once for a call that the hub wrote down, when nobody was asked
/// and the tool does not ask now.
pub fn approve(
  context: Context,
  keys: mcp_hub.Keys,
  token: String,
  reference: String,
  params: String,
  mode: mcp_hub.Mode,
  place: String,
) -> Result(Approval, CallerRefusal) {
  use #(grant, who) <- result.try(caller.verified(context, token))
  let store = autonomy.catalog(context.database, context.autonomy)
  let catalog = caller.catalog(who, store)
  use held <- result.try(own_held.check(context, keys, who.person, reference))
  use <- bool.guard(!held, Ok(mcp_hub.not_approved))
  case mcp_calls.read_params(params) {
    Error(mcp_calls.UnreadableCall(_)) -> Ok(mcp_hub.not_approved)
    Ok(#(id, arguments)) -> {
      // `mode` is what the installation says, as the gateway was told. A limit
      // of the team or the card or the person may ask all the same.
      use strict <- result.try(
        ceiling.of_session(context, context.database, grant.session_id)
        |> result.replace_error(mcp_hub.Undecided),
      )
      use asked <- result.try(of_person(strict, grant, who, reference, mode))
      // The pull request of a change needs a yes, except in the attempt of a
      // card whose owner gave it the change. `free` checks the rest.
      use standing <- result.try(
        case change_dispatch.final(id) && asked == mcp_hub.allow {
          False -> Ok(False)
          True ->
            change_dispatch.attempt(context.database, grant, who.person)
            |> result.map(option.is_some)
            |> result.replace_error(mcp_hub.Undecided)
        },
      )
      use <- bool.guard(
        change_dispatch.final(id) && asked != mcp_hub.ask && !standing,
        Ok(mcp_hub.not_approved),
      )
      let call = Call(grant:, id:, tool: reference, arguments:)
      use permitted <- result.try(bindings.permitted(
        context,
        call,
        who,
        catalog,
        keys,
        mode,
        place,
      ))
      use plan <- authorized(context, who, call, permitted)
      let request_id = send_record.request_id(grant.turn_id, id)
      use question <- result.try(
        approvals.find_question(context.database, request_id)
        |> result.map_error(broken),
      )
      let lock_route = bindings.lock_route(
        context,
        _,
        call,
        who,
        keys,
        mode,
        place,
        plan,
      )
      use <- bool.lazy_guard(question == None && asked == mcp_hub.allow, fn() {
        free(context, call, place, plan, fn(tx) {
          use now <- result.try(
            ceiling.held(context, tx, grant.session_id)
            |> result.replace_error(approvals.TryAgain),
          )
          // A limit set since then asks about the call.
          use <- bool.guard(
            now.autonomy != strict.autonomy,
            Error(approvals.TryAgain),
          )
          use _ <- result.try(lock_route(tx))
          change_dispatch.authorize(
            tx,
            grant,
            who.person,
            id,
            reference,
            arguments,
          )
        })
      })
      use <- bool.guard(
        option.then(question, fn(q) { target.plan(q.arguments) }) != plan,
        Ok(mcp_hub.not_approved),
      )
      let call =
        Call(
          ..call,
          arguments: target.action(arguments, target.fingerprint(place), plan),
        )
      let allowed = Allowed(request_id:, person: who.person)
      case held_call.begin_checked(context, call, allowed, lock_route) {
        Ok(Nil) -> Ok(mcp_hub.approved)
        Error(failure) -> refused(failure)
      }
    }
  }
}

fn of_person(
  context: Context,
  grant: identity.Grant,
  who: caller.Caller,
  reference: String,
  mode: mcp_hub.Mode,
) -> Result(mcp_hub.Mode, CallerRefusal) {
  // A limit and a person only add questions.
  use <- bool.guard(mode != mcp_hub.allow, Ok(mode))
  use governed <- result.try(
    person_calls.of(context, grant.session_id)
    |> result.replace_error(mcp_hub.Undecided),
  )
  case person_calls.mode(context, governed, who.scopes, reference, mode) {
    Ok(asked) -> Ok(asked)
    // `permitted` refuses a tool that is gone.
    Error(refusal) if refusal == mcp_hub.NoSuchTool -> Ok(mode)
    Error(_) -> Error(mcp_hub.Undecided)
  }
}

fn authorized(
  context: Context,
  who: caller.Caller,
  call: Call,
  decision: bindings.Decision,
  next: fn(Option(String)) -> Result(Approval, CallerRefusal),
) -> Result(Approval, CallerRefusal) {
  case decision {
    bindings.Permitted(owner) -> next(owner)
    bindings.Denied ->
      case bindings.deny(context, who, call, "not sent: the hub refused it") {
        Ok(Nil) -> Ok(mcp_hub.not_approved)
        Error(refusal) if refusal == approvals.NotDecided ->
          Ok(mcp_hub.not_approved)
        Error(refusal) -> Error(broken(refusal))
      }
  }
}

/// Lets a call through that `mcp_calls` wrote down and nobody was asked about.
/// `approved` once.
pub fn free(
  context: Context,
  call: Call,
  place: String,
  plan: Option(String),
  authorize: fn(pog.Connection) -> Result(Nil, approvals.Refusal),
) -> Result(Approval, CallerRefusal) {
  let turn_id = call.grant.turn_id
  use transaction <- storage.transaction(context.database, fn(failure) {
    broken(send_record.unavailable(failure))
  })
  // Stop cannot pass between this lock and the record.
  use _ <- result.try(
    sessions.lock_claim(
      transaction,
      call.grant.session_id,
      turn_id,
      call.grant.claim_number,
    )
    |> result.map_error(caller.claim_refused),
  )
  use permit <- result.try(
    approved_plan(context, transaction, call, place, plan)
    |> result.map_error(broken),
  )
  use <- bool.guard(!permit, Ok(mcp_hub.not_approved))
  case authorize(transaction) {
    Ok(Nil) -> let_through(transaction, call, place, plan)
    Error(refusal) if refusal == approvals.Denied -> Ok(mcp_hub.not_approved)
    Error(refusal) -> Error(broken(refusal))
  }
}

// A free step on a previously recorded plan still depends on the plan's yes.
fn approved_plan(
  context: Context,
  tx: pog.Connection,
  call: Call,
  place: String,
  plan: Option(String),
) -> Result(Bool, approvals.Refusal) {
  case plan {
    None -> Ok(True)
    option.Some(id) ->
      call_review.plan_automatic(
        context,
        tx,
        call.grant,
        id,
        call.id,
        call.tool,
        target.action(call.arguments, target.fingerprint(place), plan),
      )
  }
}

fn let_through(
  transaction: pog.Connection,
  call: Call,
  place: String,
  plan: Option(String),
) -> Result(Approval, CallerRefusal) {
  mcp_calls.allow_call(
    transaction,
    turn_id: call.grant.turn_id,
    call_id: call.id,
    tool: call.tool,
    arguments: call.arguments,
    place:,
    plan:,
  )
  |> result.map(fn(passage) {
    case passage {
      mcp_calls.LetThrough -> mcp_hub.approved
      mcp_calls.HeldBack -> mcp_hub.not_approved
    }
  })
  |> result.map_error(fn(refusal) {
    case refusal {
      mcp_calls.TryAgain -> mcp_hub.Undecided
      mcp_calls.Broken(detail:) -> mcp_hub.Broken("mcp calls: " <> detail)
    }
  })
}

fn refused(failure: Failure) -> Result(Approval, CallerRefusal) {
  case failure {
    held_call.Claim(refusal) -> Error(caller.claim_refused(refusal))
    held_call.Stored(refusal) ->
      case list.contains(no_yes, refusal) {
        True -> Ok(mcp_hub.not_approved)
        False -> Error(broken(refusal))
      }
  }
}

fn broken(refusal: approvals.Refusal) -> CallerRefusal {
  use <- bool.guard(refusal == approvals.TryAgain, mcp_hub.Undecided)
  mcp_hub.Broken("approvals: " <> string.inspect(refusal))
}
