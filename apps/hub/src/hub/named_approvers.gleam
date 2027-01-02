//// Who may answer the question about a call: the person of the
//// conversation, or the people whom a rule of an administrator names for the
//// tool. A rule only takes away: it never lets a call go unasked, and what
//// nobody may allow is refused.

import approval_rules.{type Rule}
import approvals
import gleam/bool
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/auto_approval
import hub/call_review
import hub/context.{type Context}
import hub/mcp/caller
import hub/send_record
import hub/team_approvers
import hub/team_roles
import identity
import people
import pog
import sessions
import storage
import task_threads

const card_seconds = 86_400

/// A later chat turn can share the session without working on the card.
pub fn on_card(
  database: pog.Connection,
  turn: team_approvers.Turn,
) -> Result(Bool, approvals.Refusal) {
  use runs <- result.map(
    task_threads.active(database, turn.id)
    |> result.replace_error(approvals.TryAgain),
  )
  list.any(runs, fn(run) { run.session_id == turn.session })
}

/// Why no question was stored.
pub type Unasked {
  /// The rules of these tools name no person in common.
  NoCommonApprover
  Refused(approvals.Refusal)
}

/// The rules as they are now.
pub fn rules(context: Context) -> Result(List(Rule), approvals.Refusal) {
  approval_rules.list(context.database) |> result.map_error(refusal)
}

/// Whether a rule names who may allow this tool.
pub fn ruled(
  context: Context,
  tool: String,
) -> Result(Bool, approvals.Refusal) {
  use rules <- result.map(rules(context))
  option.is_some(approval_rules.approvers(rules, tool))
}

/// Stores the question for whoever may answer it. A previously asked question
/// keeps its people, but cannot keep automatic review when a person must answer.
pub fn ask(
  context: Context,
  request_id request_id: String,
  call_id call_id: String,
  grant grant: identity.Grant,
  tool tool: String,
  arguments arguments: String,
  person person: String,
  asking asking: List(String),
) -> Result(Nil, Unasked) {
  use found <- result.try(
    approvals.find_question(context.database, request_id)
    |> result.map_error(Refused),
  )
  let review = fn() {
    auto_approval.review(context, grant, call_id, request_id)
  }
  case found {
    Some(question) -> {
      use <- bool.guard(
        !matches(question, grant, tool, arguments),
        Error(Refused(approvals.RequestIdReused)),
      )
      Ok(review())
    }
    None ->
      open(context, grant, request_id, call_id, tool, arguments, person, asking)
      |> result.map(fn(_) { review() })
  }
}

fn open(
  context: Context,
  grant: identity.Grant,
  request_id: String,
  call_id: String,
  tool: String,
  arguments: String,
  person: String,
  asking: List(String),
) -> Result(Nil, Unasked) {
  use _ <- result.try(
    context.conversations.right(grant.session_id)
    |> result.replace_error(Refused(approvals.TryAgain)),
  )
  let failed = fn(failure) { Refused(refusal(failure)) }
  use tx <- storage.transaction(context.database, failed)
  use _ <- result.try(
    sessions.lock_claim(tx, grant.session_id, grant.turn_id, grant.claim_number)
    |> result.replace_error(Refused(approvals.TryAgain)),
  )
  use #(candidates, coverage) <- result.try(case tool {
    // Skill changes ask the skill owner, not the reviewers of outside tools.
    "skills" -> Ok(#(team_approvers.Candidates([person], None), None))
    _ -> {
      use _ <- result.try(approval_rules.hold(tx) |> result.map_error(failed))
      use rules <- result.try(
        approval_rules.list(tx) |> result.map_error(failed),
      )
      use coverage <- result.try(
        call_review.coverage(tx, grant.turn_id, call_id, tool, arguments)
        |> result.map_error(Refused),
      )
      let governed = case coverage {
        Some(coverage) -> coverage.covered
        None -> asking
      }
      use named <- result.try(allowers(rules, governed, person))
      team_approvers.widened(context, tx, grant, rules, governed, named, person)
      |> result.map_error(Refused)
      |> result.map(fn(candidates) { #(candidates, coverage) })
    }
  })
  let approvers = candidates.people
  use humans <- result.try(
    case tool {
      "skills" -> Ok([person])
      _ -> call_review.active_humans(tx, approvers)
    }
    |> result.map_error(Refused),
  )
  use targets <- result.try(case candidates.card, humans {
    Some(_), _ -> Ok(team_approvers.manual_targets(candidates, humans))
    None, [] -> {
      // The named targets can still have a pending question, but without an
      // active human there is no automatic reviewer. A team key's principal
      // is a manual target: only a lead can answer on its behalf.
      let manual =
        list.filter(approvers, fn(id) { id != approval_rules.automatic })
      case manual {
        [] -> Error(NoCommonApprover)
        _ -> Ok(manual)
      }
    }
    None, _ -> {
      use <- bool.guard(
        !list.contains(approvers, approval_rules.automatic),
        Ok(humans),
      )
      use allowed <- result.map(
        call_review.automatic(context, tx, grant, coverage)
        |> result.map_error(Refused),
      )
      case allowed {
        True -> [approval_rules.automatic, ..humans]
        False -> humans
      }
    }
  })
  use card <- result.try(
    on_card(tx, team_approvers.Turn(grant.session_id, grant.turn_id))
    |> result.map_error(Refused),
  )
  approvals.request(
    team_approvers.requesting(tx, candidates, targets),
    mode: approvals.AlwaysAsk,
    request_id:,
    turn_id: grant.turn_id,
    tool:,
    arguments:,
    approvers: targets,
    ttl_seconds: case card {
      True -> int.max(card_seconds, context.approval_seconds)
      False -> context.approval_seconds
    },
  )
  |> result.replace(Nil)
  |> result.map_error(Refused)
}

fn matches(
  question: approvals.Question,
  grant: identity.Grant,
  tool: String,
  arguments: String,
) -> Bool {
  question.turn_id == grant.turn_id
  && question.tool == tool
  && question.arguments == arguments
}

/// Whether a locked answer may be used or has been returned to its people.
pub type Consumption {
  Spend
  Reask
}

/// The caller has locked the claim. A stale automatic answer is reopened in
/// this transaction; the caller commits that change without spending the yes.
pub fn check_answer(
  context: Context,
  tx: pog.Connection,
  grant: identity.Grant,
  call_id: String,
  tool: String,
  arguments: String,
) -> Result(Consumption, approvals.Refusal) {
  let id = send_record.request_id(grant.turn_id, call_id)
  use automatic <- result.try(
    approval_rules.automatically_answered(tx, id) |> result.map_error(refusal),
  )
  use <- bool.guard(!automatic, Ok(Spend))
  use found <- result.try(approvals.find_question(tx, id))
  use question <- result.try(option.to_result(found, approvals.ApprovalStale))
  use <- bool.guard(
    !matches(question, grant, tool, arguments),
    Error(approvals.ApprovalStale),
  )
  use <- bool.guard(question.state != approvals.Approved, Ok(Spend))
  use _ <- result.try(approval_rules.hold(tx) |> result.map_error(refusal))
  use asked <- result.try(
    approval_rules.asked_of(tx, id) |> result.map_error(refusal),
  )
  use humans <- result.try(call_review.active_humans(tx, asked))
  use <- bool.guard(humans == [], Error(approvals.Denied))
  use coverage <- result.try(call_review.coverage(
    tx,
    grant.turn_id,
    call_id,
    tool,
    arguments,
  ))
  use permitted <- result.try(call_review.automatic(
    context,
    tx,
    grant,
    coverage,
  ))
  use <- bool.guard(permitted, Ok(Spend))
  use eligible <- result.try(
    approval_rules.require_human(tx, id) |> result.map_error(refusal),
  )
  case eligible {
    True -> Ok(Reask)
    False -> Error(approvals.Denied)
  }
}

/// Check and spend in the claim transaction, or commit a return to the people.
pub fn with_answer(
  context: Context,
  grant: identity.Grant,
  call_id: String,
  tool: String,
  arguments: String,
  claim_refused: fn(sessions.Refusal) -> failure,
  approval_refused: fn(approvals.Refusal) -> failure,
  spend: fn(pog.Connection) -> Result(Nil, failure),
) -> Result(Nil, failure) {
  let checked = {
    use tx <- storage.transaction(context.database, fn(f) {
      approval_refused(refusal(f))
    })
    use _ <- result.try(
      sessions.lock_claim(
        tx,
        grant.session_id,
        grant.turn_id,
        grant.claim_number,
      )
      |> result.map_error(claim_refused),
    )
    use decision <- result.try(
      check_answer(context, tx, grant, call_id, tool, arguments)
      |> result.map_error(approval_refused),
    )
    case decision {
      Spend -> spend(tx) |> result.map(Ok)
      Reask -> Ok(Error(approval_refused(approvals.NotDecided)))
    }
  }
  result.flatten(checked)
}

/// The people whom the rules of all these tools name, or the person of the
/// conversation when no tool has a rule.
pub fn allowers(
  rules: List(Rule),
  tools: List(String),
  person: String,
) -> Result(List(String), Unasked) {
  let named =
    list.filter_map(tools, fn(tool) {
      option.to_result(approval_rules.approvers(rules, tool), Nil)
    })
  case named {
    [] -> Ok([person])
    [first, ..others] -> {
      let common =
        list.filter(first, fn(one) { list.all(others, list.contains(_, one)) })
      case common {
        [] -> Error(NoCommonApprover)
        _ -> Ok(common)
      }
    }
  }
}

/// A tool of a list that other people allow than the first one, so that no one
/// question can cover both.
pub fn apart(rules: List(Rule), tools: List(String)) -> Option(String) {
  case tools {
    [] -> None
    [first, ..others] -> {
      let people = approval_rules.approvers(rules, first)
      list.find(others, fn(tool) {
        approval_rules.approvers(rules, tool) != people
      })
      |> option.from_result
    }
  }
}

/// The tools that a question is about.
pub fn tools(tool: String, arguments: String) -> List(String) {
  case tool == caller.call_tools {
    True -> listed(arguments)
    False -> [tool]
  }
}

/// The tools in the text of a list that the person sees.
pub fn listed(text: String) -> List(String) {
  string.split(text, "\n")
  |> list.filter_map(fn(line) {
    case string.split(line, " ") {
      // A call is `1. server/tool`; `2 calls.` above the calls is not one.
      [number, tool] ->
        case string.ends_with(number, ".") {
          True -> Ok(tool)
          False -> Error(Nil)
        }
      _ -> Error(Nil)
    }
  })
  |> list.unique
}

/// What people are called, in the order of `ids`. An id that nobody has stays.
pub fn names(
  context: Context,
  ids: List(String),
) -> Result(List(String), people.Refusal) {
  use everybody <- result.map(people.everybody(context.people))
  let known = team_roles.grant_names(everybody)
  ids
  |> list.filter(fn(id) { id != approval_rules.automatic })
  |> list.map(fn(id) { dict.get(known, id) |> result.unwrap(id) })
}

/// A failure of the database as a refusal of `approvals`.
pub fn refusal(failure: storage.Failure) -> approvals.Refusal {
  call_review.refusal(failure)
}
