//// Who may answer the extra question for a critical action. Team writers may
//// act on a shared card, not in another person's team conversation.

import api_keys
import approval_card_scope.{type Scope, Scope}
import approval_rules.{type Rule}
import approvals
import autonomy_ceiling
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/autonomy
import hub/ceiling
import hub/claimed_meter
import hub/context.{type Context}
import hub/mcp/caller
import hub/paying_session
import identity
import mcp_hub
import pog
import rights
import rights_of_many
import storage
import task_threads
import turn_sessions

pub type Turn {
  Turn(session: String, id: String)
}

pub type Candidates {
  Candidates(people: List(String), card: Option(Scope))
}

/// Attach provenance only when the recorded targets include a card delegate.
pub fn requesting(
  tx: pog.Connection,
  candidates: Candidates,
  targets: List(String),
) -> approvals.Store {
  case candidates.card {
    Some(card) -> {
      case list.any(targets, fn(person) { person != card.principal }) {
        True -> approvals.requesting_for_card(tx, card)
        False -> approvals.requesting(tx)
      }
    }
    None -> approvals.requesting(tx)
  }
}

/// Only the turn bound to a live card can also ask the team's writers.
pub fn on_behalf_of(
  database: pog.Connection,
  team: String,
  turn: Turn,
  principal: String,
) -> Result(Candidates, approvals.Refusal) {
  use writers <- result.map(card_writers(database, team, turn))
  case list.filter(writers, fn(person) { person != principal }) {
    [] -> Candidates([principal], None)
    delegates ->
      Candidates([principal, ..delegates], Some(Scope(team, principal)))
  }
}

/// Prefer active delegates, but keep the original fallback even if away.
pub fn manual_targets(
  candidates: Candidates,
  active: List(String),
) -> List(String) {
  case candidates.card, active {
    _, [] -> candidates.people
    None, _ -> active
    Some(scope), _ ->
      case list.contains(active, scope.principal) {
        True -> active
        False -> [scope.principal, ..active]
      }
  }
}

fn card_writers(
  database: pog.Connection,
  team: String,
  turn: Turn,
) -> Result(List(String), approvals.Refusal) {
  use runs <- result.try(
    task_threads.active(database, turn.id)
    |> result.replace_error(approvals.TryAgain),
  )
  let shared =
    list.any(runs, fn(run) {
      run.board == team && run.session_id == turn.session
    })
  use <- bool.guard(!shared, Ok([]))
  rights_of_many.writers(database, team:)
  |> result.replace_error(approvals.TryAgain)
}

pub fn recipients(
  database: pog.Connection,
  question: approvals.Question,
  session: String,
) -> Result(List(String), approvals.Refusal) {
  use stored <- result.try(
    approval_rules.asked_of(database, question.request_id)
    |> result.map_error(refusal),
  )
  current(
    database,
    question.request_id,
    Turn(session, question.turn_id),
    stored,
  )
}

/// Current eligibility narrows the stored list; a new writer is not added.
pub fn current(
  database: pog.Connection,
  request_id: String,
  turn: Turn,
  stored: List(String),
) -> Result(List(String), approvals.Refusal) {
  use scope <- result.try(provenance(database, request_id))
  case scope {
    None -> Ok(stored)
    Some(Scope(board, principal)) -> {
      use writers <- result.map(card_writers(database, board, turn))
      list.filter(stored, fn(person) {
        person == principal || list.contains(writers, person)
      })
    }
  }
}

/// The inbox and answer preflight already check recorded membership.
pub fn visible(
  database: pog.Connection,
  question: approvals.Question,
  turn: Turn,
  person: String,
) -> Result(Bool, approvals.Refusal) {
  use <- bool.guard(question.state != approvals.Open, Ok(True))
  use card <- result.try(provenance(database, question.request_id))
  case card {
    Some(scope) if person != scope.principal ->
      still_writes(database, scope, turn, person)
    _ -> Ok(True)
  }
}

/// The answer transaction checks again before ending the wait. Keep the
/// established session-before-rights lock order; the rights lock is fail-fast.
pub fn check_answer(
  tx: pog.Connection,
  question: approvals.Question,
  turn: Turn,
  person: String,
) -> Result(Nil, approvals.Refusal) {
  use <- bool.guard(question.state != approvals.Open, Ok(Nil))
  use card <- result.try(provenance(tx, question.request_id))
  case card {
    Some(scope) if person != scope.principal -> {
      use _ <- result.try(
        turn_sessions.lock_conversations(tx, [turn.session])
        |> result.map_error(refusal),
      )
      use found <- result.try(approvals.find_question(tx, question.request_id))
      case found {
        Some(question) if question.state == approvals.Open -> {
          use held <- result.try(
            rights.try_hold_roles(tx) |> result.map_error(refusal),
          )
          use <- bool.guard(!held, Error(approvals.TryAgain))
          use eligible <- result.try(still_writes(tx, scope, turn, person))
          case eligible {
            True -> Ok(Nil)
            False -> Error(approvals.NotAnApprover)
          }
        }
        Some(_) -> Ok(Nil)
        None -> Error(approvals.UnknownRequest)
      }
    }
    _ -> Ok(Nil)
  }
}

fn still_writes(
  database: pog.Connection,
  scope: Scope,
  turn: Turn,
  person: String,
) -> Result(Bool, approvals.Refusal) {
  card_writers(database, scope.board, turn)
  |> result.map(list.contains(_, person))
}

fn provenance(
  database: pog.Connection,
  id: String,
) -> Result(Option(Scope), approvals.Refusal) {
  approval_card_scope.read(database, id) |> result.map_error(refusal)
}

fn refusal(failure: storage.Failure) -> approvals.Refusal {
  case failure {
    storage.Unavailable -> approvals.TryAgain
    storage.Constraint(name:) -> approvals.Failed(name)
    storage.Defect(detail:) -> approvals.Failed(detail)
  }
}

/// Named rules and limits that ask on their own keep their answerers.
pub fn widened(
  context: Context,
  tx: pog.Connection,
  grant: identity.Grant,
  rules: List(Rule),
  tools: List(String),
  approvers: List(String),
  principal: String,
) -> Result(Candidates, approvals.Refusal) {
  let unchanged = Ok(Candidates(approvers, None))
  let ruled =
    list.any(tools, fn(tool) { approval_rules.approvers(rules, tool) != None })
  use <- bool.guard(ruled || tools == [], unchanged)
  use limited <- result.try(
    ceiling.of_session(context, tx, grant.session_id)
    |> result.replace_error(approvals.TryAgain),
  )
  use <- bool.guard(limited.autonomy != autonomy.Full, unchanged)
  use root <- result.try(
    paying_session.of(tx, grant.session_id)
    |> result.replace_error(approvals.TryAgain),
  )
  use payer <- result.try(
    api_keys.payer(tx, session_id: root)
    |> result.replace_error(approvals.TryAgain),
  )
  use <- bool.guard(payer != None, unchanged)
  use right <- result.try(
    claimed_meter.session_right(rights.in_transaction(tx), root)
    |> result.replace_error(approvals.TryAgain),
  )
  case right.team {
    None -> unchanged
    Some(team) -> {
      let scopes = caller.scopes(right, grant)
      let catalog = mcp_hub.catalog(tx)
      let critical =
        list.all(tools, fn(tool) {
          case mcp_hub.describe_tool(catalog, scopes:, reference: tool) {
            Ok(about) -> about.mode == mcp_hub.ask_alone
            Error(_) -> False
          }
        })
      use <- bool.guard(!critical, unchanged)
      use enabled <- result.try(
        autonomy_ceiling.team_asks(tx, team)
        |> result.replace_error(approvals.TryAgain),
      )
      use <- bool.guard(!enabled, unchanged)
      on_behalf_of(tx, team, Turn(grant.session_id, grant.turn_id), principal)
    }
  }
}
