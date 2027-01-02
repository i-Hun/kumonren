//// Granted writes have no undo contract. They require a human answer when
//// the installation or a personal choice requires that question. Only a
//// deletion is critical: the other writes ask in Limited mode, or where the
//// person set by hand to be asked about what cannot be undone.

import autonomy_ceiling
import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/autonomy
import hub/call_review
import hub/ceiling
import hub/context.{type Context, Context}
import hub/keyed_get.{
  type Failure, type Request, type Review, HumanYes, Proceed, Unavailable,
}
import hub/person_calls
import hub/team_approvers
import identity
import person_autonomy.{Final}
import pog
import rights.{type SessionRight}

pub fn review(
  context: Context,
  session_id: String,
  method: String,
) -> Result(Review, Failure) {
  use context <- result.try(
    ceiling.of_session(context, context.database, session_id)
    |> result.replace_error(Unavailable),
  )
  // Only deletion is critical. Other writes still use the person's rules.
  let context = case
    context.autonomy == autonomy.Critical && method != "DELETE"
  {
    True -> Context(..context, autonomy: autonomy.Full)
    False -> context
  }
  case autonomy.asks(context.autonomy, undo: autonomy.CannotBeTakenBack) {
    True -> Ok(HumanYes)
    False -> {
      use governed <- result.map(
        person_calls.of(context, session_id)
        |> result.replace_error(Unavailable),
      )
      case asks(governed, method) {
        True -> HumanYes
        False -> Proceed
      }
    }
  }
}

/// Only the extra team question widens a bodyless deletion's answerers.
pub fn answerers(
  context: Context,
  transaction: pog.Connection,
  grant: identity.Grant,
  right: SessionRight,
  request: Request,
) -> Result(team_approvers.Candidates, Failure) {
  let principal = Ok(team_approvers.Candidates([right.person], None))
  case right.team, request.method, request.body {
    Some(team), "DELETE", None -> {
      use effective <- result.try(
        ceiling.of_session(context, transaction, grant.session_id)
        |> result.replace_error(Unavailable),
      )
      use <- bool.guard(effective.autonomy != autonomy.Full, principal)
      use enabled <- result.try(
        autonomy_ceiling.team_asks(transaction, team)
        |> result.replace_error(Unavailable),
      )
      use <- bool.guard(!enabled, principal)
      let turn = team_approvers.Turn(grant.session_id, grant.turn_id)
      use candidates <- result.try(
        team_approvers.on_behalf_of(transaction, team, turn, right.person)
        |> result.replace_error(Unavailable),
      )
      use active <- result.map(
        call_review.active_humans(transaction, candidates.people)
        |> result.replace_error(Unavailable),
      )
      let people = team_approvers.manual_targets(candidates, active)
      team_approvers.Candidates(..candidates, people:)
    }
    _, _, _ -> principal
  }
}

fn asks(governed: person_calls.Governed, method: String) -> Bool {
  let asks = person_calls.asks(governed, "bash", Some(Final))
  case governed {
    person_calls.ByLevel(..) -> asks && method == "DELETE"
    person_calls.ByPerson(resolved:, ..) | person_calls.ByProgram(resolved:) ->
      asks
      && {
        method == "DELETE"
        || resolved.careful
        || list.contains(resolved.explicit_asks, Final)
        || dict.has_key(resolved.tools, "bash")
      }
  }
}
